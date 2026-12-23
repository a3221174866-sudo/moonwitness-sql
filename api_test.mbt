///|
test "library contract keeps UNKNOWN, SQL NULL and diagnostic JSON separate" {
  let original = "SELECT v FROM t WHERE (v>=0 AND v<=1 AND v!=1) OR v IS NULL"
  let rewritten = "SELECT v FROM t WHERE NOT (v<0 OR v>=1)"
  let result = @moonwitness_sql.search(original, rewritten)
  guard result is Found(w, b) else {
    fail("NULL should distinguish the filters")
  }
  assert_true(b.checked > 0)
  assert_true(w.tables[0].rows == [[@moonwitness_sql.Null]])
  assert_true(
    @moonwitness_sql.evaluate(original, w.tables).rows == w.original.rows,
  )
  assert_true(w.rewritten.rows.is_empty())
  let wire = @json.parse(result.report())
  guard wire
    is {
      "status": String("found"),
      "witness": {
        "delta": [
          {
            "row": [Null],
            "before": Number(1.0, ..),
            "after": Number(0.0, ..),
            ..
          },
        ],
        "sql": String(s),
        ..
      },
      ..
    } else {
    fail("bad witness payload")
  }
  assert_eq(s, w.sql)
}

///|
test "a bounded miss and a syntax error cannot masquerade as one another" {
  let q = "select k from t"
  let r = @moonwitness_sql.search(q, q, budget=2)
  assert_true(
    @json.parse(r.report())
    is {
      "status": String("not_found"),
      "bounds": { "checked": Number(2.0, ..), "exhausted": False, .. },
      ..
    },
  )
  let message = "无法比较 \"name\" \n🦊"
  guard @json.parse(@moonwitness_sql.report_error(message))
    is { "status": String("invalid"), "message": String(s), .. } else {
    fail("invalid report")
  }
  assert_eq(s, message)
}
