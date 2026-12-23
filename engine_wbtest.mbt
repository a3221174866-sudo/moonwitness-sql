///|
fn data(rows : Array[Array[Cell]]) -> Array[Table] {
  [{ name: "t", columns: ["k", "v"], rows, }]
}

///|
test "ON pads nonmatches once even when WHERE would remove them" {
  let db : Array[Table] = [
    { name: "a", columns: ["id"], rows: [[Num(1)], [Num(2)], [Null]], },
    {
      name: "b",
      columns: ["k", "state"],
      rows: [
        [Num(1), Txt("ok")],
        [Num(1), Txt("ok")],
        [Num(2), Txt("no")],
        [Null, Txt("ok")],
      ],
    },
  ]
  let sql = "select a.id,b.state from a left join b on a.id=b.k"
  let on = evaluate(sql + " and b.state='ok'", db)
  let wh = evaluate(sql + " where b.state='ok'", db)
  assert_true(
    on.rows ==
    [[Num(1), Txt("ok")], [Num(1), Txt("ok")], [Num(2), Null], [Null, Null]],
  )
  assert_true(wh.rows == [[Num(1), Txt("ok")], [Num(1), Txt("ok")]])
  assert_true(on.trace.padded == 2 && wh.trace.padded == 1)
}

///|
test "self join uses disjoint column slots and multiplicity" {
  let db = data([[Num(1), Num(1)], [Num(1), Num(2)]])
  let out = evaluate(
    "select a.v,b.v from t a inner join t b on a.k=b.k where a.v<b.v", db,
  )
  assert_true(out.rows == [[Num(1), Num(2)]])
}

///|
test "all combinations of TRUE FALSE and UNKNOWN" {
  let ts = [Yes, No, Unknown]
  let expected = [[Yes, No, Unknown], [No, No, No], [Unknown, No, Unknown]]
  for i, x in ts {
    for j, y in ts {
      assert_true(both(x, y) == expected[i][j])
    }
  }
  let db = data([[Null, Num(1)], [Null, Num(0)], [Num(2), Num(0)]])
  assert_true(
    evaluate("select k from t where not k=1 or v=1", db).rows ==
    [[Null], [Num(2)]],
  )
  assert_true(evaluate("select k from t where k=null", db).rows.is_empty())
}

///|
test "implicit group on empty input, explicit empty groups, all null" {
  let q = "select count(*),count(v),sum(v),min(v),max(v) from t"
  assert_true(
    evaluate(q, data([])).rows == [[Num(0), Num(0), Null, Null, Null]],
  )
  assert_true(evaluate(q + " group by k", data([])).rows == [])
  assert_true(
    evaluate(q, data([[Null, Null]])).rows ==
    [[Num(1), Num(0), Null, Null, Null]],
  )
}

///|
test "group NULLs together, eliminate duplicates inside aggregates before HAVING" {
  let db = data([
    [Null, Num(-1)],
    [Null, Num(-1)],
    [Null, Num(2)],
    [Num(1), Num(0)],
  ])
  let r = evaluate(
    "select k,count(*),count(distinct v),sum(distinct v),min(v),max(v) from t group by k having count(v)>1",
    db,
  )
  assert_true(r.rows == [[Null, Num(3), Num(2), Num(1), Num(-1), Num(2)]])
  assert_true(
    evaluate("select distinct k from t", db).rows == [[Null], [Num(1)]],
  )
}

///|
test "UTF8 order differs from UTF16 around supplementary characters" {
  let db = data([[Null, Txt("🦊")], [Num(3), Txt("\uE000")], [Null, Num(7)]])
  assert_true(
    evaluate("select max(v),min(v) from t", db).rows == [[Txt("🦊"), Num(7)]],
  )
  assert_true(
    evaluate("select v from t where v>'\uE000'", db).rows == [[Txt("🦊")]],
  )
}

///|
fn fails_eval(q : String, db : Array[Table]) -> Bool {
  try {
    ignore(evaluate(q, db))
    false
  } catch {
    Invalid(_) => true
  }
}

///|
test "reject missing bindings, bare columns and unsupported SUM input" {
  let db = data([[Null, Txt("2")]])
  for
    q in [
      "select sum('2') from t", "select k from t having count(*)>1", "select sum(v) from t",
      "select k,count(v) from t", "select z from t", "select k from q", "select k from t a join t b on a.k=b.k",
      "select a.k from t", "select count(*) from t group by v having k>1",
    ] {
    assert_true(fails_eval(q, db))
  }
  assert_true(fails_eval("select k from t", data([[Null]])))
  assert_true(fails_eval("select v from t", data([[Null, Num(1000001)]])))
  assert_true(fails_eval("select v from t", db + db))
}

///|
test "SQLite BINARY compares by byte prefix, never by byte length first" {
  let db = data([[Null, Txt("O'Brien")], [Null, Txt("🦊")], [Null, Txt("z")]])
  assert_true(
    evaluate("select min(v),max(v) from t", db).rows ==
    [[Txt("O'Brien"), Txt("🦊")]],
  )
  assert_true(
    evaluate("select v from t where v>'abc'", db).rows ==
    [[Txt("🦊")], [Txt("z")]],
  )
}

///|
test "self-join sum stays in range at the public evaluation limit" {
  let db = data(Array::make(32, [Num(0), Num(1000000)]))
  let sql = "select sum(a.v),count(*) from t a inner join t b on a.k=b.k"
  assert_true(evaluate(sql, db).rows == [[Num(1024000000), Num(1024)]])
  db[0].rows.push([Num(0), Num(0)])
  assert_true(fails_eval(sql, db))
}

///|
test "schema width and duplicate names are validated before execution" {
  let table : Table = { name: "t", columns: ["k", "k"], rows: [], }
  assert_true(fails_eval("select k from t", [table]))
  assert_true(fails_eval("select a,b,c,d,e,f,g,h,i from t", []))
  let t : Table = {
    name: "t",
    columns: Array::makei(65, i => "col" + i.to_string()),
    rows: [],
  }
  assert_true(fails_eval("select col0 from t", [t]))
}
