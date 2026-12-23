// Execute the actual Worker source and embedded binary from the distributable.
// No browser automation dependency and no network access for the worker.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import { execFileSync } from 'node:child_process'
const page = readFileSync('dist/index.html', 'utf8')
const binary = page.match(/<script id="binary"[^>]*>([^<]+)<\/script>/)[1]
const code = page.match(/<script id="worker"[^>]*>([\s\S]*?)<\/script>/)[1]
assert.deepEqual(Buffer.from(binary, 'base64'), readFileSync('dist/moonwitness.wasm'))
assert.ok(page.includes(readFileSync('web/app.js', 'utf8')))
assert.ok(page.includes(readFileSync('web/style.css', 'utf8')))
const bin = '_build/native/release/build/cmd/moonwitness/moonwitness.exe'
const sql = 'select k from t'
let reply
const env = vm.createContext({
  atob,
  postMessage: (x) => {
    reply = structuredClone(x)
  },
})
vm.runInContext(code, env)
for (const [a, b, rows, budget] of [
  [sql + " where k='🦊'", sql + " where k='北京'", 2, 4096],
  [sql, 'select distinct k from t', 1, 30],
  [sql, 'select * from t', 2, 4096],
]) {
  reply = undefined
  await env.onmessage({ data: { binary, queries: [a, b], rows, budget } })
  let answer
  try {
    answer = execFileSync(bin, ['--json', '--rows', String(rows), '--budget', String(budget), a, b])
  } catch (e) {
    assert.equal(e.status, 2)
    answer = e.stdout
  }
  assert.deepEqual(reply, JSON.parse(answer))
}
console.log('Standalone HTML: embedded Wasm, Worker, styles and application verified')
