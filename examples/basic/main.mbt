///|
fn main {
  let result = @sql.search(
    "SELECT count(*) FROM items", "SELECT count(price) FROM items",
  ) catch {
    @sql.Invalid(msg) => {
      println(msg)
      return
    }
  }
  match result {
    Found(w, _) => println(w.sql)
    NotFound(b) =>
      println("No witness in \{b.checked} databases. Equivalence remains open.")
  }
}
