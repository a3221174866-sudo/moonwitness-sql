// Timings include input transfer, parsing, search, shrinking when applicable,
// JSON output and decoding. Module creation, Worker startup and DOM are excluded.
import { readFileSync } from 'node:fs'
import { performance } from 'node:perf_hooks'
import assert from 'node:assert/strict'
import { cpus } from 'node:os'
const bytes = readFileSync('dist/moonwitness.wasm')
const core = new WebAssembly.Instance(new WebAssembly.Module(bytes)).exports
function compare(a, b) {
  core.reset()
  for (const [index, sql] of [a, b].entries())
    for (const c of sql) core.push(index, c.codePointAt(0))
  const length = core.compare(4096, 2)
  let text = ''
  for (let i = 0; i < length; i++) text += String.fromCharCode(core.read(i))
  return JSON.parse(text)
}
const prefix = 'SELECT a.id,b.total FROM a LEFT JOIN b ON a.id=b.id'
const late = prefix + ' WHERE b.status='
const cases = [
  ['on-where', prefix + " AND b.status='paid'", late + "'paid'", 'found'],
  ['late-column', late + "'paid'", late + "'open'", 'found'],
  ['budget', prefix, prefix + ' WHERE a.id IS NULL OR a.id IS NOT NULL', 'not_found'],
]
const warmup = 10,
  rounds = 51
console.log(
  JSON.stringify({
    node: process.version,
    cpu: cpus()[0].model,
    arch: process.arch,
    wasm_bytes: bytes.length,
    warmup,
    rounds,
    budget: 4096,
    max_rows: 2,
  }),
)
for (const [name, a, b, status] of cases) {
  const times = []
  const reference = compare(a, b)
  assert.equal(reference.status, status)
  for (let i = -warmup; i < rounds; i++) {
    const start = performance.now()
    const actual = compare(a, b)
    const dt = performance.now() - start
    assert.deepEqual(actual, reference)
    if (i >= 0) times.push(dt)
  }
  times.sort((x, y) => x - y)
  const quantile = (p) => Number(times[Math.ceil(rounds * p) - 1].toFixed(4))
  console.log(
    JSON.stringify({
      name,
      a,
      b,
      status,
      checked: reference.bounds.checked,
      median_ms: quantile(0.5),
      p95_ms: quantile(0.95),
    }),
  )
}
