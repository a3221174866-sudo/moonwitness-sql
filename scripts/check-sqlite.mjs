// SQLite runs in its own process. Compare original inputs, not just our
// canonical renderer: a parser bug must not silently change both sides.
import { execFileSync, spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
const bin = '_build/native/release/build/cmd/moonwitness/moonwitness.exe'
const wasm = new WebAssembly.Module(readFileSync('_build/wasm-gc/release/build/cmd/web/web.wasm'))
assert.deepEqual(WebAssembly.Module.imports(wasm), [])
const web = new WebAssembly.Instance(wasm).exports
const cli = (...args) => execFileSync(bin, args, { encoding: 'utf8' }).trim()
const version = execFileSync('sqlite3', ['--version'], { encoding: 'utf8' }).trim()
console.log('SQLite CLI', version)
function sqlite(input) {
  return execFileSync('sqlite3', ['-bail', '-batch', '-init', '/dev/null', '-json', ':memory:'], {
    input,
    encoding: 'utf8',
  }).trim()
}
function checkWeb(a, b, budget = 4096, rows = 2) {
  web.reset()
  for (const [i, s] of [a, b].entries()) for (const c of s) web.push(i, c.codePointAt(0))
  const n = web.compare(budget, rows)
  let s = ''
  for (let i = 0; i < n; i++) s += String.fromCharCode(web.read(i))
  return JSON.parse(s)
}
const bag = (rows) => rows.map((r) => JSON.stringify(r)).sort()
function quote(v) {
  if (typeof v === 'string') return "'" + v.replaceAll("'", "''") + "'"
  return v === null ? 'NULL' : String(v)
}
function oracle(query, tables, width) {
  let src = ''
  for (const { name, columns, rows } of tables) {
    src += 'CREATE TABLE "' + name + '" (' + columns.map((c) => '"' + c + '"').join(',') + ');\n'
    for (const row of rows)
      src += 'INSERT INTO "' + name + '" VALUES (' + row.map(quote).join(',') + ');\n'
  }
  const cols = Array.from({ length: width }, (_, i) => 'c' + i)
  const out = sqlite(
    src + 'WITH oracle(' + cols.join(',') + ') AS (' + query + '\n) SELECT * FROM oracle;',
  )
  return bag(JSON.parse(out || '[]').map((r) => Object.values(r)))
}
const tab = (name, columns, rows) => ({ name, columns, rows })
const t = (rows) => [tab('t', ['k', 'v'], rows)]
const dbs = [
  t([]),
  t([[null, null]]),
  t([
    [1, null],
    [1, 0],
    [1, 0],
    [2, -3],
    [null, 2],
    [null, null],
  ]),
  t([
    [0, 0],
    [-1, -1],
    [1, 1],
    [2, 1000000],
    [1, -1000000],
  ]),
  t([
    ["O'Brien", 1],
    ['上海', 2],
    ['🦊', -1],
    ['\uE000', 1],
    ['1', 1],
    [1, 1],
    ['', 0],
  ]),
]
const statements = [
  'SELECT k,v FROM t',
  'SELECT DISTINCT k,v FROM t',
  'SELECT count(*), count(v), count(DISTINCT k) FROM t',
  'SELECT sum(v),sum(DISTINCT v),min(k),max(k),min(v),max(v) FROM t',
  'SELECT k, count(*),sum(v) FROM t GROUP BY k HAVING count(v)>0',
  'SELECT k,v FROM t GROUP BY k,v HAVING count(*)>=2',
  'SELECT count(*) FROM t HAVING sum(v) IS NULL',
  'SELECT k FROM t WHERE NOT (v<>0 AND k IS NOT NULL) OR v < -1',
  "SELECT k FROM t WHERE k >= '上海' AND k < '🦊'",
  "SELECT k FROM t WHERE k='O''Brien' OR k IS NULL",
  'SELECT k FROM t WHERE NOT (k = NULL OR v=0)',
  'SELECT a.v, b.v FROM t a LEFT JOIN t b ON a.k=b.k AND b.v<>0 WHERE a.v IS NULL OR b.v IS NOT NULL',
  'SELECT a.k, count(b.v), sum(a.v) FROM t a JOIN t b ON a.k=b.k GROUP BY a.k',
  'SELECT DISTINCT a.k FROM t a LEFT JOIN t b ON a.k=b.k WHERE b.k IS NULL',
]
const predicates = ['k=1', 'k=NULL', 'v<>0', 'v>1', 'v IS NULL', 'k IS NOT NULL']
for (const op of ['AND', 'OR'])
  for (const x of predicates)
    for (const y of predicates) {
      statements.push('SELECT k,v FROM t WHERE NOT (' + x + ' ' + op + ' ' + y + ')')
    }
let count = 0
for (const db of dbs)
  for (const q of statements) {
    const result = JSON.parse(cli('--eval', q, JSON.stringify(db)))
    assert.deepEqual(
      bag(result.rows),
      oracle(q, db, result.columns.length),
      JSON.stringify({ db, q }),
    )
    count++
  }
const prefix = 'SELECT a.id,b.state FROM a LEFT JOIN b ON a.id=b.id'
const late = 'SELECT a.id,b.total FROM a LEFT JOIN b ON a.id=b.id WHERE b.status='
const pairs = [
  [late + "'paid'", late + "'open'"],
  [
    'SELECT a.k,b.v FROM t a LEFT OUTER JOIN t b ON a.k=b.k AND b.v<=0',
    'SELECT a.k,b.v FROM t a INNER JOIN t b ON a.k=b.k WHERE b.v<=0',
  ],
  ['SELECT min(k) as lo FROM t', 'SELECT max(k) AS hi FROM t'],
  [
    'SELECT k FROM t WHERE (k>=-1 AND k<=1) OR k IS NULL',
    'SELECT k FROM t WHERE NOT (k < -1 OR k>1)',
  ],
  [
    'SELECT k,COUNT(v) AS n FROM t GROUP BY k HAVING COUNT(v)>0',
    'SELECT k,COUNT(*) AS n FROM t GROUP BY k HAVING COUNT(*)>0',
  ],
  [prefix + " AND b.state='paid'", prefix + " WHERE b.state='paid'"],
  [prefix, prefix.replace('LEFT', 'INNER')],
  ['SELECT count(*) FROM t', 'SELECT count(k) FROM t'],
  ['SELECT k FROM t', 'SELECT DISTINCT k FROM t'],
  ['SELECT k FROM t WHERE k=NULL', 'SELECT k FROM t WHERE k IS NULL'],
  ['SELECT sum(k) FROM t', 'SELECT sum(DISTINCT k) FROM t'],
  ['SELECT k FROM t GROUP BY k HAVING count(*)>=2', 'SELECT k FROM t GROUP BY k HAVING count(*)>2'],
  ["SELECT k FROM t WHERE k='O''Brien'", "SELECT k FROM t WHERE k='🦊'"],
  ['SELECT k FROM t WHERE k>19', 'SELECT k FROM t WHERE k>=19'],
  ['SELECT k FROM t WHERE NOT k=1 OR k=1', 'SELECT k FROM t'],
  ['SELECT count(*) FROM t', 'SELECT count(*) FROM t GROUP BY k'],
  ['SELECT a.id FROM a JOIN b ON a.id=b.id', 'SELECT DISTINCT a.id FROM a JOIN b ON a.id=b.id'],
  ['SELECT count(*) FROM t a JOIN t b ON a.k=b.k', 'SELECT count(*) FROM t'],
]
let deleted = 0
for (const [a, b] of pairs) {
  const report = JSON.parse(cli('--json', a, b))
  assert.deepEqual(checkWeb(a, b), report)
  assert.equal(report.status, 'found', a)
  const w = report.witness
  assert.ok(w.delta.length)
  const width = w.original.columns.length
  const x = oracle(a, w.tables, width),
    y = oracle(b, w.tables, width)
  assert.notDeepEqual(x, y)
  assert.deepEqual(bag(w.original.rows), x)
  assert.deepEqual(bag(w.rewritten.rows), y)
  const sql = cli('--sql', a, b)
  assert.equal(sql, w.sql.trim())
  sqlite(sql)
  const [setup, queries] = sql.split('-- A\n')
  const [ca, cb] = queries.split('-- B\n')
  const replay = (q) =>
    bag(
      JSON.parse(
        sqlite(
          setup +
            'WITH result(' +
            Array.from({ length: width }, (_, i) => 'c' + i).join(',') +
            ') AS (' +
            q.trim().slice(0, -1) +
            ') SELECT * FROM result;',
        ) || '[]',
      ).map((r) => Object.values(r)),
    )
  assert.deepEqual(replay(ca), x)
  assert.deepEqual(replay(cb.split('\nROLLBACK;')[0]), y)
  for (const [i, t] of w.tables.entries())
    for (const j of t.rows.keys()) {
      const db = structuredClone(w.tables)
      db[i].rows.splice(j, 1)
      assert.deepEqual(oracle(a, db, width), oracle(b, db, width))
      deleted++
    }
}
const same = 'SELECT k FROM t'
for (const limit of [1, 31, 4096]) {
  const r = checkWeb(same, same, limit)
  assert.deepEqual(r, JSON.parse(cli('--json', '--budget', String(limit), same, same)))
  assert.equal(r.status, 'not_found')
  assert.equal(r.bounds.exhausted, limit >= 31)
}
const invalid = [
  '',
  'select * from a',
  same + ';drop table t',
  'SELECT x FROM t WHERE (((x',
  'SELECT 999999999999999 FROM t',
  'select k as y from t where y=1',
  "select k from t group by k having max(k)>sum('1')",
]
for (const q of invalid) {
  const r = spawnSync(bin, ['--json', q, same], { encoding: 'utf8' })
  assert.equal(r.status, 2)
  assert.deepEqual(checkWeb(q, same), JSON.parse(r.stdout))
}
const miss = spawnSync(bin, ['--sql', same, same], { encoding: 'utf8' })
assert.equal(miss.status, 1)
assert.equal(miss.stdout, '')
console.log(
  JSON.stringify({
    databases: dbs.length,
    queries: statements.length,
    sqlite_comparisons: count,
    replayed_pairs: pairs.length,
    irreducibility_checks: deleted,
    miss_checks: 3,
    invalid_checks: invalid.length,
  }),
)
