///|
fn witness(a : String, b : String) -> Witness raise {
  guard search(a, b) is Found(w, _) else { fail("expected a witness") }
  let x = evaluate(a, w.tables)
  let y = evaluate(b, w.tables)
  assert_true(x.rows == w.original.rows && y.rows == w.rewritten.rows)
  assert_true(tally(x.rows) != tally(y.rows))
  for t in w.tables {
    for i in 0..<t.rows.length() {
      let removed = t.rows.remove(i)
      let a1 = evaluate(a, w.tables)
      let b1 = evaluate(b, w.tables)
      assert_true(tally(a1.rows) == tally(b1.rows))
      t.rows.insert(i, removed)
    }
  }
  w
}

///|
test "left join predicate movement shrinks to an unmatched customer" {
  let q = "select c.id,o.state from customer c left join orders o on c.id=o.customer"
  let w = witness(q + " and o.state='paid'", q + " where o.state='paid'")
  assert_true(w.removed > 0 && size(w.tables) == 1)
  assert_true(
    w.delta.length() == 1 && w.delta[0].before == 1 && w.delta[0].after == 0,
  )
  assert_true(w.original.trace.padded == 1 && w.rewritten.trace.filtered == 0)
}

///|
test "multiplicity changes even when both queries return the same set" {
  let w = witness("select k from t", "select distinct k from t")
  assert_true(w.delta[0].before == 2 && w.delta[0].after == 1)
  assert_true(size(w.tables) == 2)
}

///|
test "aggregate counterexamples and row irreducibility" {
  let w = witness("select count(*) from t", "select count(k) from t")
  assert_true(w.tables[0].rows == [[Null]])
  ignore(witness("select sum(k) from t", "select sum(distinct k) from t"))
  ignore(
    witness(
      "select k from t group by k having count(*)>1", "select k from t group by k having count(*)>2",
    ),
  )
  ignore(
    witness(
      "select a.x from t a join t b on a.x=b.x", "select a.x from t a left join t b on a.x=b.x",
    ),
  )
}

///|
test "no witness within 5^0 + 5^1 + 5^2 assignments, budget cut and exact boundary" {
  let q = "select x from t"
  for (budget, expected) in [(1, false), (30, false), (31, true), (32, true)] {
    guard search(q, q + " where x is null or x is not null", budget~)
      is NotFound(b) else {
      fail("different")
    }
    assert_true(b.exhausted == expected && b.checked == budget.min(31))
  }
  guard search(q, "select distinct x from t", max_rows=1) is NotFound(one) else {
    fail("wrong bound")
  }
  assert_true(one.exhausted && one.checked == 6)
}

///|
test "budget and shape errors cannot be reported as NotFound" {
  for
    (a, b, n) in [
      ("x", "x", 10),
      ("select 1 from t", "select 1,2 from t", 3),
      ("select 1 from t", "select 1 from t", 0),
    ] {
    let rejected = try {
      ignore(search(a, b, budget=n))
      false
    } catch {
      Invalid(_) => true
    }
    assert_true(rejected)
  }
}

///|
test "replay is canonical and quotes text, drops user comments" {
  let w = witness(
    "select 'O''Brien' from t -- ignore me", "select '上海' from t",
  )
  assert_true(w.sql.contains("'O''Brien'"))
  assert_false(w.sql.contains("ignore me"))
  assert_true(w.sql.has_suffix("ROLLBACK;\n"))
}

///|
test "mixed-radix enumeration visits distinct assignments exactly once" {
  let c = catalog([parse("select sum(x),min(y) from t")])
  let domain = domain_for(c)
  let cur = cursor(c, domain, 2, 3)
  let seen : Map[String, Bool] = Map([])
  while !cur.done {
    let key = fixture_sql(cur.db)
    assert_false(seen.contains(key))
    seen[key] = true
    cur.advance()
  }
  assert_true(seen.length() == 4 * 5 * 4 * 5)
}

///|
test "a filter on the last RHS column is reachable under a small budget" {
  let prefix = "select a.id,b.total from a left join b on a.id=b.id where b.status="
  guard search(prefix + "'paid'", prefix + "'open'", budget=512) is Found(w, _) else {
    fail("starved late column")
  }
  assert_true(w.original.rows.length() + w.rewritten.rows.length() == 1)
}

///|
test "reject ambiguous aliases instead of inventing data columns" {
  for
    sql in [
      "select k as y from t where y=1", "select k y from t group by y", "select count(*) as n from t having max(n)>0",
      "select 1 as expr from t where expr is null",
    ] {
    let rejected = try {
      ignore(search(sql, sql))
      false
    } catch {
      Invalid(_) => true
    }
    assert_true(rejected)
  }
  let q = "select k as y from t where t.y=1"
  guard search(q, q, budget=1) is NotFound(b) else { fail("qualified column") }
  assert_true(b.schema[0].columns == ["k", "y"])
  let s = "select k as k from t where k=1"
  assert_true(search(s, s) is NotFound(_))
}
