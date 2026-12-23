let core
onmessage = async ({ data: { binary, queries, budget, rows } }) => {
  try {
    if (!core)
      core = (await WebAssembly.instantiate(Uint8Array.from(atob(binary), (c) => c.charCodeAt(0))))
        .instance.exports
    core.reset()
    for (const [i, q] of queries.entries()) for (const c of q) core.push(i, c.codePointAt(0))
    const len = core.compare(budget, rows)
    let text = ''
    for (let i = 0; i < len; i++) text += String.fromCharCode(core.read(i))
    postMessage(JSON.parse(text))
  } catch (error) {
    postMessage({
      status: 'invalid',
      message: '无法运行 Wasm-GC，请使用新版浏览器。' + error.message,
    })
  }
}
