// Regenerate statements from accepted syntax, never splice arbitrary source
// text, comments or a second user statement into the downloadable script.

///|
fn ident_sql(name : String) -> String {
  "\"" + name.replace_all(old="\"", new="\"\"") + "\""
}

///|
fn literal(v : Cell) -> String {
  match v {
    Null => "NULL"
    Num(n) => n.to_string()
    Txt(t) => "'" + t.replace_all(old="'", new="''") + "'"
  }
}

///|
fn Expr::sql(e : Expr) -> String {
  match e {
    Lit(x) => literal(x)
    Col("", k) => ident_sql(k)
    Col(t, k) => ident_sql(t) + "." + ident_sql(k)
    Agg(f, d, a) => {
      let arg = match a {
        None => "*"
        Some(x) => x.sql()
      }
      f.to_upper() + "(" + (if d { "DISTINCT " } else { "" }) + arg + ")"
    }
  }
}

///|
fn Pred::sql(p : Pred) -> String {
  match p {
    Compare(op, x, y) => x.sql() + " " + op + " " + y.sql()
    IsNull(e, n) => e.sql() + (if n { " IS NOT NULL" } else { " IS NULL" })
    Both(a, b) => "(" + a.sql() + " AND " + b.sql() + ")"
    Either(a, b) => "(" + a.sql() + " OR " + b.sql() + ")"
    Neg(x) => "NOT (" + x.sql() + ")"
  }
}

///|
fn Source::sql(s : Source) -> String {
  ident_sql(s.name) + " AS " + ident_sql(s.tag)
}

///|
fn Query::sql(q : Query) -> String {
  let b = StringBuilder()
  b.write_string(if q.distinct { "SELECT DISTINCT " } else { "SELECT " })
  let fs = q.fields.mapi(fn(i, e) { e.sql() + " AS " + ident_sql(q.labels[i]) })
  b.write_string(fs.join(", ") + " FROM " + q.base.sql())
  if q.join is Some((left, t, on)) {
    b.write_string(if left { " LEFT JOIN " } else { " INNER JOIN " })
    b.write_string(t.sql() + " ON " + on.sql())
  }
  if q.filter is Some(p) {
    b.write_string(" WHERE " + p.sql())
  }
  if !q.keys.is_empty() {
    b.write_string(" GROUP BY " + q.keys.map(fn(k) { k.sql() }).join(", "))
  }
  if q.having is Some(p) {
    b.write_string(" HAVING " + p.sql())
  }
  b.to_string() + ";"
}

///|
fn fixture_sql(db : Array[Table]) -> String {
  let b = StringBuilder()
  for t in db {
    let table = ident_sql(t.name)
    b.write_string(
      "CREATE TEMP TABLE " +
      table +
      " (" +
      t.columns.map(ident_sql).join(", ") +
      ");\n",
    )
    for r in t.rows {
      b.write_string(
        "INSERT INTO " +
        table +
        " VALUES (" +
        r.map(literal).join(", ") +
        ");\n",
      )
    }
  }
  b.to_string()
}

///|
fn replay(db : Array[Table], a : Query, b : Query) -> String {
  "-- MoonWitness SQL | SQLite UTF-8 | run in a fresh :memory: session\nBEGIN;\n" +
  fixture_sql(db) +
  "-- A\n" +
  a.sql() +
  "\n-- B\n" +
  b.sql() +
  "\nROLLBACK;\n"
}
