///|
/// Column order is explicit. Repeated rows are significant.
#derive(ToJson, Eq)
pub(all) struct Table {
  name : String
  columns : Array[String]
  rows : Array[Array[Cell]]
}

///|
priv struct Catalog {
  tables : Array[Table]
  literals : Array[Cell]
  numeric : Array[(String, String)]
}

///|
fn Catalog::table(c : Catalog, name : String) -> Table {
  for t in c.tables {
    if t.name == name {
      return t
    }
  }
  let t : Table = { name, columns: [], rows: [], }
  c.tables.push(t)
  t
}

///|
fn sources(q : Query) -> Array[Source] {
  match q.join {
    Some((_, r, _)) => [q.base, r]
    None => [q.base]
  }
}

///|
fn origin(q : Query, tag : String) -> Source raise SqlError {
  if tag == "" {
    guard q.join is None else {
      raise Invalid("JOIN 中请用表名或别名限定每个列名")
    }
    return q.base
  }
  for s in sources(q) {
    if tag == s.tag {
      return s
    }
  }
  raise Invalid("未知的表或别名「\{tag}」")
}

///|
fn Pred::visit(
  p : Pred,
  f : (Expr) -> Unit raise SqlError,
) -> Unit raise SqlError {
  match p {
    Compare(_, a, b) => {
      f(a)
      f(b)
    }
    IsNull(e, _) => f(e)
    Neg(e) => e.visit(f)
    Both(a, b) | Either(a, b) => {
      a.visit(f)
      b.visit(f)
    }
  }
}

///|
fn is_grouped(q : Query) -> Bool {
  !q.keys.is_empty() || q.fields.any(fn(x) { x is Agg(_, _, _) })
}

///|
fn bind_expr(
  c : Catalog,
  q : Query,
  e : Expr,
  grouped : Bool,
  numeric : Bool,
) -> Unit raise SqlError {
  match e {
    Col(tag, name) => {
      let s = origin(q, tag)
      if grouped {
        guard q.keys.any(fn(k) {
          match k {
            Col(t, n) => n == name && (t == "" || t == s.tag)
            _ => false
          }
        }) else {
          raise Invalid("未分组列「\{name}」不能和聚合混用")
        }
      }
      let cols = c.table(s.name).columns
      if !cols.contains(name) {
        cols.push(name)
      }
      guard cols.length() <= 8 else {
        raise Invalid("每个表最多引用 8 列")
      }
      if numeric && !c.numeric.contains((s.name, name)) {
        c.numeric.push((s.name, name))
      }
    }
    Lit(x) => {
      if numeric && x is Txt(_) {
        raise Invalid("SUM 只支持整数和 NULL")
      }
      if x != Null && !c.literals.contains(x) {
        c.literals.push(x)
      }
    }
    Agg(op, _, a) =>
      if a is Some(arg) {
        bind_expr(c, q, arg, false, op == "sum")
      }
  }
}

///|
// Without a declared schema, an unqualified reference could mean a physical
// column or a SELECT alias. Never manufacture a column to resolve this.
fn check_label(q : Query, e : Expr) -> Unit raise SqlError {
  match e {
    Col("", k) =>
      if q.display_only.contains(k) {
        raise Invalid(
          "「\{k}」与输出别名重名。请写出原表达式，或用表名限定实际列",
        )
      }
    Agg(_, _, Some(arg)) => check_label(q, arg)
    _ => ()
  }
}

///|
fn catalog(queries : Array[Query]) -> Catalog raise SqlError {
  let c : Catalog = { tables: [], literals: [], numeric: [], }
  for q in queries {
    for s in sources(q) {
      ignore(c.table(s.name))
    }
    let grouped = is_grouped(q)
    if !grouped && q.having is Some(_) {
      raise Invalid("HAVING 需要分组或 SELECT 聚合")
    }
    for e in q.keys {
      check_label(q, e)
      bind_expr(c, q, e, false, false)
    }
    for e in q.fields {
      bind_expr(c, q, e, grouped, false)
    }
    if q.join is Some((_, _, p)) {
      p.visit(e => bind_expr(c, q, e, false, false))
    }
    if q.filter is Some(p) {
      p.visit(e => check_label(q, e))
      p.visit(e => bind_expr(c, q, e, false, false))
    }
    if q.having is Some(p) {
      p.visit(e => check_label(q, e))
      p.visit(e => bind_expr(c, q, e, true, false))
    }
  }
  for t in c.tables {
    if t.columns.is_empty() {
      t.columns.push("_unit")
    }
  }
  c
}

// Bind once, outside the search loop. A joined row is represented by the
// concatenated input rows, so a projected column costs one indexed lookup.

///|
priv enum Slot {
  Field(Int32)
  Constant(Cell)
  Reduce(String, Bool, Slot?)
}

///|
priv enum Cond {
  Cmp(String, Slot, Slot)
  Missing(Slot, Bool)
  Not(Cond)
  And(Cond, Cond)
  Or(Cond, Cond)
}

///|
priv struct Plan {
  projections : Array[Slot]
  distinct : Bool
  first : Int32
  join : (Bool, Int32, Cond)?
  filter : Cond?
  keys : Array[Slot]
  having : Cond?
  grouped : Bool
}

///|
fn index_of(db : Array[Table], name : String) -> Int32 raise SqlError {
  guard db.search_by(fn(t) { t.name == name }) is Some(i) else {
    raise Invalid("缺少表「\{name}」")
  }
  i
}

///|
fn slot(db : Array[Table], q : Query, e : Expr) -> Slot raise SqlError {
  match e {
    Col(tag, col) => {
      let s = origin(q, tag)
      let t = db[index_of(db, s.name)]
      guard t.columns.search(col) is Some(k) else {
        raise Invalid("缺少列 \{s.name}.\{col}")
      }
      if s.tag == q.base.tag {
        Field(k)
      } else {
        Field(db[index_of(db, q.base.name)].columns.length() + k)
      }
    }
    Lit(v) => Constant(v)
    Agg(op, d, a) =>
      Reduce(
        op,
        d,
        match a {
          None => None
          Some(x) => Some(slot(db, q, x))
        },
      )
  }
}

///|
fn bind_cond(db : Array[Table], q : Query, p : Pred) -> Cond raise SqlError {
  match p {
    Compare(op, l, r) => Cmp(op, slot(db, q, l), slot(db, q, r))
    IsNull(e, n) => Missing(slot(db, q, e), n)
    Both(a, b) => And(bind_cond(db, q, a), bind_cond(db, q, b))
    Either(a, b) => Or(bind_cond(db, q, a), bind_cond(db, q, b))
    Neg(e) => Not(bind_cond(db, q, e))
  }
}

///|
fn compile_query(db : Array[Table], q : Query) -> Plan raise SqlError {
  {
    projections: q.fields.map(e => slot(db, q, e)),
    distinct: q.distinct,
    first: index_of(db, q.base.name),
    join: match q.join {
      Some((l, s, p)) => Some((l, index_of(db, s.name), bind_cond(db, q, p)))
      None => None
    },
    filter: match q.filter {
      Some(p) => Some(bind_cond(db, q, p))
      None => None
    },
    keys: q.keys.map(e => slot(db, q, e)),
    having: match q.having {
      Some(p) => Some(bind_cond(db, q, p))
      None => None
    },
    grouped: is_grouped(q),
  }
}
