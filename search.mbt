///|
/// One signed bag difference, represented as two exact multiplicities.
#derive(ToJson)
pub struct Difference {
  row : Array[Cell]
  before : Int32
  after : Int32
}

///|
/// A row-deletion-irreducible database, not necessarily a global minimum.
#derive(ToJson)
pub struct Witness {
  tables : Array[Table]
  original : Output
  rewritten : Output
  delta : Array[Difference]
  start_rows : Int32
  removed : Int32
  shrink_checks : Int32
  sql : String
}

///|
/// The explicit finite domain applies independently to every column.
/// SUM operands use the subset of numeric values and NULL.
#derive(ToJson)
pub struct Bounds {
  checked : Int32
  budget : Int32
  max_rows : Int32
  domain : Array[Cell]
  schema : Array[Table]
  numeric : Array[(String, String)]
  exhausted : Bool
}

///|
pub(all) enum Verdict {
  Found(Witness, Bounds)
  NotFound(Bounds)
}

///|
fn tally(rows : Array[Array[Cell]]) -> Map[Array[Cell], Int32] {
  let m = Map([])
  for row in rows {
    m[row] = m.get_or_default(row, 0) + 1
  }
  m
}

///|
fn difference(a : Output, b : Output) -> Array[Difference] {
  let x = tally(a.rows)
  let y = tally(b.rows)
  let changes = []
  for row, n in x {
    let m = y.get_or_default(row, 0)
    if n != m {
      changes.push(Difference::{ row, before: n, after: m, })
    }
  }
  for row, n in y {
    if !x.contains(row) {
      changes.push(Difference::{ row, before: 0, after: n, })
    }
  }
  changes
}

///|
priv struct Pair {
  a : Query
  b : Query
  x : Plan
  y : Plan
}

///|
fn Pair::run(pair : Pair, db : Array[Table]) -> (Output, Output) {
  (execute(db, pair.x, pair.a.labels), execute(db, pair.y, pair.b.labels))
}

///|
fn Pair::differs(pair : Pair, db : Array[Table]) -> Bool {
  let (a, b) = pair.run(db)
  a.rows.length() != b.rows.length() ||
  (a.rows != b.rows && tally(a.rows) != tally(b.rows))
}

///|
fn size(db : Array[Table]) -> Int32 {
  db.fold(init=0, fn(n, t) { n + t.rows.length() })
}

///|
fn reduce_rows(pair : Pair, db : Array[Table]) -> Witness {
  let start_rows = size(db)
  let mut checks = 0
  // Restart after a deletion. A formerly indispensable row may have become
  // removable (e.g. a HAVING threshold after a different group vanished).
  let mut changed = true
  while changed {
    changed = false
    for t in db {
      let mut i = t.rows.length()
      while i > 0 {
        i -= 1
        let saved = t.rows.remove(i)
        checks += 1
        if pair.differs(db) {
          changed = true
        } else {
          t.rows.insert(i, saved)
        }
      }
    }
  }
  let (original, rewritten) = pair.run(db)
  {
    tables: db,
    original,
    rewritten,
    delta: difference(original, rewritten),
    start_rows,
    removed: start_rows - size(db),
    shrink_checks: checks,
    sql: replay(db, pair.a, pair.b),
  }
}

///|
fn domain_for(c : Catalog) -> Array[Cell] {
  let pool : Array[Cell] = [Num(1), Null, Num(0)]
  for v in c.literals {
    if !pool.contains(v) {
      pool.push(v)
    }
  }
  for v in c.literals {
    if v is Num(n) {
      for x in [n - 1, n + 1] {
        if x >= -1000000 && x <= 1000000 && !pool.contains(Num(x)) {
          pool.push(Num(x))
        }
      }
    }
  }
  for v in [Num(-1), Txt("")] {
    if !pool.contains(v) {
      pool.push(v)
    }
  }
  pool
}

// Each cursor enumerates one table-cardinality vector. Round-robin scheduling
// avoids spending the entire budget on a single table shape. The odometer
// visits every ordered assignment once, without allocating the product.

///|
priv struct Cursor {
  db : Array[Table]
  active : Array[Int32]
  digits : Array[Int32]
  radices : Array[Array[Cell]]
  mut done : Bool
}

///|
fn cursor(
  c : Catalog,
  domain : Array[Cell],
  shape : Int32,
  base : Int32,
) -> Cursor {
  let mut code = shape
  let db = []
  let radices = []
  let numbers = domain.filter(fn(v) { !(v is Txt(_)) })
  for t in c.tables {
    let n = code % base
    code /= base
    let rows = []
    for _ in 0..<n {
      rows.push(Array::make(t.columns.length(), Num(1)))
      for k in t.columns {
        radices.push(
          if c.numeric.contains((t.name, k)) {
            numbers
          } else {
            domain
          },
        )
      }
    }
    db.push(Table::{ ..t, rows, })
  }
  {
    db,
    active: [],
    digits: Array::make(radices.length(), 0),
    radices,
    done: false,
  }
}

///|
// Enumerate by Hamming distance from the all-ones assignment. Each nonempty
// support is an increasing combination of cell indices. Its digits take all
// nonzero values before moving on to the next support. This avoids starving
// a predicate on the last column while preserving exact exhaustion counts.
fn Cursor::advance(cur : Cursor) -> Unit {
  let n = cur.radices.length()
  let subset = cur.active
  let k = subset.length()
  let mut carry = true
  for pos in subset {
    cur.digits[pos] += 1
    if cur.digits[pos] < cur.radices[pos].length() {
      carry = false
      break
    }
    cur.digits[pos] = 1
  }
  if carry {
    for pos in subset {
      cur.digits[pos] = 0
    }
    let mut j = k - 1
    while j >= 0 && subset[j] == n - k + j {
      j -= 1
    }
    if j < 0 {
      if k == n {
        cur.done = true
        return
      }
      subset.push(k)
      for i in 0..<k {
        subset[i] = i
      }
    } else {
      subset[j] += 1
      for i in (j + 1)..<k {
        subset[i] = subset[i - 1] + 1
      }
    }
    for pos in subset {
      cur.digits[pos] = 1
    }
  }
  let mut i = 0
  for t in cur.db {
    for row in t.rows {
      for j in 0..<row.length() {
        row[j] = cur.radices[i][cur.digits[i]]
        i += 1
      }
    }
  }
}

///|
fn make_bounds(
  c : Catalog,
  domain : Array[Cell],
  checked : Int32,
  budget : Int32,
  max_rows : Int32,
  exhausted : Bool,
) -> Bounds {
  {
    checked,
    budget,
    max_rows,
    domain,
    schema: c.tables,
    numeric: c.numeric,
    exhausted,
  }
}

///|
/// Compare results as unordered bags by position. NotFound is evidence
/// about the inspected finite assignments only. Invalid SQL raises SqlError.
pub fn search(
  original : String,
  rewritten : String,
  budget~ : Int32 = 4096,
  max_rows~ : Int32 = 2,
) -> Verdict raise SqlError {
  guard budget >= 1 && budget <= 50000 && max_rows >= 1 && max_rows <= 3 else {
    raise Invalid("预算需在 1–50000，单表行数上限需在 1–3")
  }
  let a = parse(original) catch { Invalid(s) => raise Invalid("A · " + s) }
  let b = parse(rewritten) catch { Invalid(s) => raise Invalid("B · " + s) }
  guard a.fields.length() == b.fields.length() else {
    raise Invalid("两条查询的输出列数不同，请先对齐投影")
  }
  let c = catalog([a, b])
  let pair : Pair = {
    a,
    b,
    x: compile_query(c.tables, a),
    y: compile_query(c.tables, b),
  }
  let domain = domain_for(c)
  let base = max_rows + 1
  let shapes = c.tables.fold(init=1, fn(n, _) { n * base })
  let cursors = Array::makei(shapes, fn(i) {
    cursor(c, domain, shapes - 1 - i, base)
  })
  let mut checked = 0
  let mut active = shapes
  while active > 0 && checked < budget {
    for cur in cursors {
      if cur.done {
        continue
      }
      checked += 1
      if pair.differs(cur.db) {
        return Found(
          reduce_rows(pair, cur.db),
          make_bounds(c, domain, checked, budget, max_rows, false),
        )
      }
      cur.advance()
      if cur.done {
        active -= 1
      }
      if checked == budget {
        break
      }
    }
  }
  NotFound(make_bounds(c, domain, checked, budget, max_rows, active == 0))
}
