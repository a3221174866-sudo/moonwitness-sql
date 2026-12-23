///|
#derive(Eq)
priv enum Truth {
  Yes
  No
  Unknown
}

///|
fn truth(x : Bool) -> Truth {
  if x {
    Yes
  } else {
    No
  }
}

///|
fn negate(t : Truth) -> Truth {
  match t {
    Yes => No
    No => Yes
    Unknown => Unknown
  }
}

///|
fn both(a : Truth, b : Truth) -> Truth {
  if a == No || b == No {
    No
  } else if a == Yes && b == Yes {
    Yes
  } else {
    Unknown
  }
}

// SQLite: untyped columns, no numeric coercion, BINARY UTF-8 collation.

///|
fn order(a : Cell, b : Cell) -> Int32 {
  match (a, b) {
    (Num(x), Num(y)) => x.compare(y)
    (Txt(x), Txt(y)) => @utf8.encode(x).lexical_compare(@utf8.encode(y))
    (Txt(_), _) => 1
    (_, Txt(_)) => -1
    (Null, Null) => 0
    (Null, _) => -1
    _ => 1
  }
}

///|
fn value(s : Slot, row : Array[Cell], group : Array[Array[Cell]]) -> Cell {
  match s {
    Field(i) => row[i]
    Constant(c) => c
    Reduce(op, unique, arg) => {
      guard arg is Some(e) else { return Num(group.length()) }
      let seen : Map[Cell, Bool] = Map([])
      let mut result : Cell = Null
      let mut total = 0
      let mut n = 0
      for r in group {
        let v = value(e, r, group)
        if v == Null || (unique && seen.contains(v)) {
          continue
        }
        if unique {
          seen[v] = true
        }
        n += 1
        match op {
          "sum" => if v is Num(x) { total += x }
          "min" => if result == Null || order(v, result) < 0 { result = v }
          "max" => if result == Null || order(v, result) > 0 { result = v }
          _ => ()
        }
      }
      match op {
        "count" => Num(n)
        "sum" => if n == 0 { Null } else { Num(total) }
        _ => result
      }
    }
  }
}

///|
fn test_cond(p : Cond, row : Array[Cell], group : Array[Array[Cell]]) -> Truth {
  match p {
    Cmp(op, a, b) => {
      let x = value(a, row, group)
      let y = value(b, row, group)
      if x == Null || y == Null {
        return Unknown
      }
      let k = order(x, y)
      truth(
        match op {
          "=" | "==" => k == 0
          "!=" | "<>" => k != 0
          ">" => k > 0
          ">=" => k >= 0
          "<" => k < 0
          _ => k <= 0
        },
      )
    }
    Missing(e, neg) => truth((value(e, row, group) == Null) != neg)
    Not(a) => negate(test_cond(a, row, group))
    And(a, b) => both(test_cond(a, row, group), test_cond(b, row, group))
    Or(a, b) =>
      negate(
        both(negate(test_cond(a, row, group)), negate(test_cond(b, row, group))),
      )
  }
}

///|
/// Cardinalities after each logical step. NULL-extension happens before WHERE.
#derive(ToJson)
pub struct Trace {
  input : Int32
  joined : Int32
  padded : Int32
  filtered : Int32
  projected : Int32
  output : Int32
}

///|
#derive(ToJson)
pub struct Output {
  columns : Array[String]
  rows : Array[Array[Cell]]
  trace : Trace
}

///|
fn execute(db : Array[Table], plan : Plan, labels : Array[String]) -> Output {
  let input = db[plan.first].rows
  let mut padded = 0
  let joined = match plan.join {
    None => input
    Some((left, i, on)) => {
      let result = []
      let other = db[i]
      let padding = Array::make(other.columns.length(), Null)
      for r in input {
        let mut found = false
        for s in other.rows {
          let row = r + s
          if test_cond(on, row, []) == Yes {
            result.push(row)
            found = true
          }
        }
        if left && !found {
          result.push(r + padding)
          padded += 1
        }
      }
      result
    }
  }
  let filtered = match plan.filter {
    None => joined
    Some(p) => joined.filter(fn(r) { test_cond(p, r, []) == Yes })
  }
  let projected = []
  if plan.grouped {
    let groups : Map[Array[Cell], Array[Array[Cell]]] = Map([])
    // No keys means a single group, including over empty input.
    if plan.keys.is_empty() {
      groups[[]] = filtered
    } else {
      for r in filtered {
        let key = plan.keys.map(fn(k) { value(k, r, []) })
        groups.get_or_init(key, fn() { [] }).push(r)
      }
    }
    for _, g in groups {
      let r = if g.is_empty() { [] } else { g[0] }
      if plan.having is Some(h) && test_cond(h, r, g) != Yes {
        continue
      }
      projected.push(plan.projections.map(fn(s) { value(s, r, g) }))
    }
  } else {
    for r in filtered {
      projected.push(plan.projections.map(fn(s) { value(s, r, []) }))
    }
  }
  let rows = if plan.distinct {
    let seen : Map[Array[Cell], Bool] = Map([])
    projected.filter(fn(r) {
      if seen.contains(r) {
        false
      } else {
        seen[r] = true
        true
      }
    })
  } else {
    projected
  }
  {
    columns: labels,
    rows,
    trace: {
      input: input.length(),
      joined: joined.length(),
      padded,
      filtered: filtered.length(),
      projected: projected.length(),
      output: rows.length(),
    },
  }
}

///|
/// Evaluate a supported SELECT on a caller-provided, lower-case, untyped
/// database. Up to 32 rows/table and integer magnitudes <= 1,000,000 keep
/// even a SUM over a self-join inside signed 32-bit range.
pub fn evaluate(sql : String, db : Array[Table]) -> Output raise SqlError {
  let q = parse(sql)
  let c = catalog([q])
  let names = []
  for t in db {
    if names.contains(t.name) {
      raise Invalid("表名重复")
    }
    names.push(t.name)
    guard t.rows.length() <= 32 && t.columns.length() <= 64 else {
      raise Invalid("输入表最多 32 行、64 列")
    }
    for i, k in t.columns {
      if t.columns.search(k) != Some(i) {
        raise Invalid("列名重复")
      }
    }
    for row in t.rows {
      guard row.length() == t.columns.length() else {
        raise Invalid("行宽与列数不符")
      }
      for i, x in row {
        if x is Num(n) && (n > 1000000 || n < -1000000) {
          raise Invalid("整数超出范围")
        }
        if x is Txt(_) && c.numeric.contains((t.name, t.columns[i])) {
          raise Invalid("SUM 不支持文本")
        }
      }
    }
  }
  execute(db, compile_query(db, q), q.labels)
}
