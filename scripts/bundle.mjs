import { readFileSync, mkdirSync, writeFileSync, copyFileSync } from 'node:fs'
const wasm = '_build/wasm-gc/release/build/cmd/web/web.wasm'
const read = (file) => readFileSync('web/' + file, 'utf8')
const page = read('index.html')
  .replace('/*@STYLE@*/', () => read('style.css'))
  .replace('@BINARY@', () => readFileSync(wasm).toString('base64'))
  .replace('/*@WORKER@*/', () => read('worker.js'))
  .replace('/*@APP@*/', () => read('app.js'))
mkdirSync('dist', { recursive: true })
writeFileSync('dist/index.html', page)
copyFileSync(wasm, 'dist/moonwitness.wasm')
console.log('dist/index.html · standalone Wasm-GC demo · ' + Buffer.byteLength(page) + ' bytes')
