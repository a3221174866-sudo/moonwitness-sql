///|
fn refuses(sql : String) -> Bool {
  try {
    ignore(parse(sql))
    false
  } catch {
    Invalid(_) => true
  }
}

///|
test "comments, escaped quotes, aggregates and operator precedence" {
  let q = parse(
    "/* Read */ SELECT a.id, COUNT(DISTINCT b.x) AS n FROM A a LEFT OUTER JOIN b ON a.id=b.k WHERE NOT b.x = 'it''s' OR b.x IS NULL AND a.id>=-1 GROUP BY a.id HAVING COUNT(*) > 0; -- ok",
  )
  assert_true(q.labels == ["id", "n"])
  assert_true(q.fields[1] is Agg("count", true, Some(Col("b", "x"))))
  assert_true(
    q.filter
    is Some(
      Either(
        Neg(Compare("=", _, Lit(Txt("it's")))),
        Both(IsNull(_, false), Compare(">=", _, Lit(Num(-1)))),
      ),
    ),
  )
  assert_true(q.join is Some((true, _, _)))
}

///|
test "incomplete and unsupported syntax fails closed" {
  for
    s in [
      "select x from sqlite_master", "select 10k from t", "select v+1 from t", "select a.x from a join b a on a.x=a.y",
      "select 1 from t group by 1", "", "select", "select * from a", "select 1.5 from t",
      "select - from t", "select sum(max(x)) from t", "select x from a right join b on a.k=b.k",
      "select count(distinct *) from t", "select x from t where x = 'cut", "select a from a /*",
      "select x from t where x in (1)", "select x from t order by x", "select x from t; delete from t",
      "select x from t where sum(x)>0",
    ] {
    assert_true(refuses(s))
  }
}

///|
test "parser limits are errors, including deeply nested NOT" {
  assert_true(refuses("select 1 from t where " + "not ".repeat(30) + "1=1"))
  assert_true(refuses("select 1000001 from t"))
  assert_true(refuses("select 'a\u0000b' from t"))
  assert_true(refuses("select '" + "字".repeat(4100) + "' from t"))
}

///|
test "token and UTF-16 size limits distinguish exact fit from overflow" {
  let terms = "select " + "v,".repeat(126) + "v from t"
  assert_false(refuses(terms))
  assert_true(refuses(terms + ";"))
  let s = "select '🦊' from t"
  let fit = s + " ".repeat(4096 - s.length())
  assert_false(refuses(fit))
  assert_true(refuses(fit + " "))
}
