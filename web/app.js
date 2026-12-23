'use strict'
const $ = (id) => document.getElementById(id)
const elem = (tag, text, cls) => {
  const x = document.createElement(tag)
  if (text != null) x.textContent = text
  if (cls) x.className = cls
  return x
}
if (!/Mac|iPhone|iPad/.test(navigator.platform))
  document.querySelector('kbd').textContent = 'Ctrl ↵'
const base =
  'SELECT c.id, o.status\nFROM customers c\nLEFT JOIN orders o\n  ON c.id = o.customer_id\n'
const cases = [
  ['外连接筛选', base + " AND o.status = 'paid'", base + "WHERE o.status = 'paid'"],
  ['空值计数', 'SELECT COUNT(*) AS n\nFROM items', 'SELECT COUNT(price) AS n\nFROM items'],
  ['重复行', 'SELECT city\nFROM users', 'SELECT DISTINCT city\nFROM users'],
  [
    '分组过滤',
    'SELECT team, SUM(points) AS score\nFROM games\nGROUP BY team\nHAVING COUNT(*) >= 2',
    'SELECT team, SUM(points) AS score\nFROM games\nGROUP BY team\nHAVING COUNT(*) > 2',
  ],
  ['三值逻辑', 'SELECT id FROM visits\nWHERE id IS NULL', 'SELECT id FROM visits\nWHERE id = NULL'],
  ['未命中示例', 'SELECT x FROM t', 'SELECT x FROM t\nWHERE x IS NULL OR x IS NOT NULL'],
]
const editors = [$('a'), $('b')]
const out = $('out')
const binary = $('binary').textContent.trim()
const workerURL = URL.createObjectURL(
  new Blob([$('worker').textContent], { type: 'text/javascript' }),
)
let job
function paint(input) {
  const layer = $('paint-' + input.id)
  layer.replaceChildren()
  if (input.value.length > 4096) {
    layer.textContent = input.value
    return
  }
  // Only decoration. Input, WHERE logic, and every comparison go to MoonBit.
  for (const [s] of input.value.matchAll(
    /'([^']|'')*'|--[^\n]*|\/\*[\s\S]*?\*\/|\b(?:select|as|from|inner|join|left|outer|where|on|and|not|or|group|by|having|is|null|sum|count|min|max|distinct)\b|[\w]+|[^\w]/gi,
  )) {
    const type = s.startsWith("'")
      ? 'i'
      : s.startsWith('--') || s.startsWith('/*')
        ? 'em'
        : /^(select|as|from|inner|join|left|outer|where|on|and|not|or|group|by|having|is|null|sum|count|min|max|distinct)$/i.test(
              s,
            )
          ? 'b'
          : ''
    layer.append(type ? elem(type, s) : document.createTextNode(s))
  }
  layer.scrollTo(input.scrollLeft, input.scrollTop)
}
function idle(clear = true) {
  if (job) {
    job.terminate()
    job = null
  }
  $('run').disabled = false
  out.setAttribute('aria-busy', 'false')
  if (clear)
    for (const btn of $('cases').querySelectorAll('button'))
      btn.setAttribute('aria-pressed', 'false')
  out.replaceChildren(elem('p', '输入已更新。点击「搜索反例」重新比较。', 'standby'))
}
function table(columns, rows, changes = [], side = '') {
  const div = elem('div', null, 'scroll'),
    t = elem('table'),
    head = elem('tr')
  for (const c of columns) head.append(elem('th', c))
  if (side) head.append(elem('th', ''))
  t.createTHead().append(head)
  const body = t.createTBody()
  if (!rows.length) {
    const td = elem('td', '没有返回行', 'empty')
    td.colSpan = columns.length + (side ? 1 : 0)
    body.insertRow().append(td)
  }
  // delta counts are produced in the kernel. Only mark the excess copies.
  const marked = new Map()
  for (const d of changes) {
    const excess = side === 'A' ? d.before - d.after : d.after - d.before
    if (excess > 0) marked.set(JSON.stringify(d.row), excess)
  }
  for (const row of rows) {
    const tr = body.insertRow()
    const key = JSON.stringify(row)
    const hot = marked.get(key) > 0
    if (hot) {
      tr.className = 'changed'
      marked.set(key, marked.get(key) - 1)
    }
    for (const v of row) {
      const td = tr.insertCell()
      if (v === null) td.append(elem('small', 'NULL'))
      else td.textContent = JSON.stringify(v)
      td.title = td.textContent
    }
    if (side)
      tr.append(elem('td', hot ? (side === 'A' ? '−  改写后缺失' : '+  改写后新增') : '', 'note'))
  }
  div.append(t)
  return div
}
function section(title, n, child, cls = 'result') {
  const x = elem('div', null, cls),
    heading = elem('div', title, 'result-head')
  heading.append(elem('span', n + ' 行', 'stat'))
  x.append(heading, child)
  return x
}
function explanation(w) {
  const a = w.original.trace,
    b = w.rewritten.trace
  if (
    a.padded === 1 &&
    b.padded === 1 &&
    a.joined === 1 &&
    b.joined === 1 &&
    a.filtered !== b.filtered
  ) {
    const kept = a.filtered ? 'A' : 'B',
      dropped = a.filtered ? 'B' : 'A'
    return (
      '右表没有匹配的记录，LEFT JOIN 补了一行 NULL。' +
      kept +
      ' 保留了这行，' +
      dropped +
      ' 的 WHERE 把它过滤掉了。'
    )
  }
  if (a.padded !== b.padded || (a.padded && a.filtered !== b.filtered))
    return (
      '外连接补 NULL 的行数为 A ' +
      a.padded +
      ' 行、B ' +
      b.padded +
      ' 行。经过 WHERE 后各剩 ' +
      a.filtered +
      ' 行和 ' +
      b.filtered +
      ' 行。'
    )
  if (a.projected === b.projected && a.output !== b.output)
    return (
      '两侧投影后都有 ' +
      a.projected +
      ' 行，去重后分别保留 ' +
      a.output +
      ' 行和 ' +
      b.output +
      ' 行。重复次数会影响结果。'
    )
  if (a.filtered !== b.filtered)
    return (
      '过滤后 A 保留 ' +
      a.filtered +
      ' 行，B 保留 ' +
      b.filtered +
      ' 行。WHERE 只保留条件为真的记录。'
    )
  if (a.projected !== b.projected)
    return '经过分组、HAVING 和投影后，A 有 ' + a.projected + ' 行，B 有 ' + b.projected + ' 行。'
  return '两条查询在同一组输入上返回了不同的值，红色标出变化的行。'
}
function download(sql) {
  const a = elem('a')
  a.href = URL.createObjectURL(new Blob([sql], { type: 'application/sql;charset=utf-8' }))
  a.download = 'moonwitness.sql'
  document.body.append(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(a.href), 1000)
}
function render(r) {
  out.setAttribute('aria-busy', 'false')
  $('run').disabled = false
  out.replaceChildren()
  const b = r.bounds,
    w = r.witness
  if (r.status === 'invalid') {
    out.append(elem('h2', '无法比较这组输入', 'headline invalid'), elem('p', r.message, 'sub'))
    return
  }
  if (!w) {
    out.append(
      elem('h2', '有界搜索内未找到反例', 'headline neutral'),
      elem(
        'p',
        (b.exhausted ? '已遍历所设有限域' : '已达到搜索上限') +
          '，共检查 ' +
          b.checked.toLocaleString('en-US') +
          ' 个数据库。这个结果不能证明两条 SQL 等价。',
        'sub',
      ),
    )
  } else {
    const sum = elem('div', null, 'summary'),
      lead = elem('div')
    const lost = w.delta.reduce((n, d) => n + Math.max(0, d.before - d.after), 0)
    const gain = w.delta.reduce((n, d) => n + Math.max(0, d.after - d.before), 0)
    const note =
      lost && gain
        ? '移除 ' + lost + ' 行，新增 ' + gain + ' 行'
        : [lost ? '少了 ' + lost + ' 行' : '', gain ? '新增 ' + gain + ' 行' : '']
            .filter(Boolean)
            .join('，')
    lead.append(
      elem('h2', '已找到反例 · 改写后' + note, 'headline'),
      elem('p', explanation(w), 'sub'),
    )
    const save = elem('button', '↓  导出复现 SQL')
    save.id = 'export'
    save.onclick = () => download(w.sql)
    sum.append(lead, save)
    const grid = elem('div', null, 'grid results')
    for (const [s, x] of [
      ['A', w.original],
      ['B', w.rewritten],
    ]) {
      grid.append(
        section(
          s === 'A' ? 'A  ·  原始结果' : 'B  ·  改写后',
          x.rows.length,
          table(x.columns, x.rows, w.delta, s),
        ),
      )
    }
    const d = elem('details'),
      head = elem('summary', '查看反例数据')
    head.append(
      elem('span', '输入从 ' + w.start_rows + ' 行缩减到 ' + (w.start_rows - w.removed) + ' 行'),
    )
    const inputs = elem('div', null, 'grid details')
    for (const t of w.tables)
      inputs.append(section(t.name, t.rows.length, table(t.columns, t.rows), 'input'))
    d.append(
      head,
      inputs,
      elem(
        'p',
        '已尝试删行 ' + w.shrink_checks + ' 次。逐行删除到无法再删，不保证全局最小。',
        'sub',
      ),
    )
    const flow = elem('details')
    const flowTitle = elem('summary', '对比执行过程')
    flowTitle.append(elem('span', '查看各阶段行数'))
    const stages = elem('div', null, 'trace')
    const counts = (label, { trace: t }) => [
      label,
      t.input,
      t.joined,
      t.padded,
      t.filtered,
      t.projected,
      t.output,
    ]
    stages.append(
      table(
        ['查询', '主表输入', '连接后', '其中补 NULL', '过滤后', '投影后', '最终输出'],
        [counts('A', w.original), counts('B', w.rewritten)],
      ),
    )
    flow.append(
      flowTitle,
      stages,
      elem(
        'p',
        '补 NULL 的行已计入连接结果。投影行数在分组与 HAVING 之后、DISTINCT 之前统计。',
        'sub',
      ),
    )
    out.append(sum, grid, d, flow)
  }
  const more = elem('details'),
    title = elem('summary', '搜索范围')
  title.append(
    elem(
      'span',
      '已检查 ' + b.checked.toLocaleString('en-US') + ' 个数据库 · 每表 0–' + b.max_rows + ' 行',
    ),
  )
  more.append(
    title,
    elem('p', '按两侧列名推断无类型表。所有列均可空，不假设唯一键或外键。', 'sub'),
    elem('p', '列值候选集 ' + JSON.stringify(b.domain) + '。SUM 的输入列排除文本。', 'sub'),
  )
  for (const t of b.schema)
    more.append(elem('p', t.name + ' (' + t.columns.join(', ') + ')', 'sub'))
  out.append(more)
}
function run() {
  idle(false)
  const queries = editors.map((e) => e.value)
  if (queries.some((q) => q.length > 4096))
    return render({ status: 'invalid', message: '单条查询最多 4096 个 UTF-16 单元。' })
  $('run').disabled = true
  out.setAttribute('aria-busy', 'true')
  out.replaceChildren(elem('p', '正在本机搜索…', 'standby'))
  let runner
  try {
    runner = job = new Worker(workerURL)
  } catch {
    return render({
      status: 'invalid',
      message: '浏览器阻止了本地 Worker，请使用支持 Web Worker 的浏览器。',
    })
  }
  runner.onmessage = (e) => {
    if (job === runner) {
      runner.terminate()
      job = null
      render(e.data)
    }
  }
  runner.onerror = () => {
    if (job === runner) {
      idle(false)
      render({ status: 'invalid', message: '浏览器未能启动 Worker，请检查本地脚本权限。' })
    }
  }
  runner.postMessage({
    binary,
    queries,
    budget: Number($('budget').value),
    rows: Number($('rows').value),
  })
}
for (const e of editors) {
  e.oninput = () => {
    idle()
    paint(e)
  }
  e.onscroll = () => $('paint-' + e.id).scrollTo(e.scrollLeft, e.scrollTop)
}
for (const b of document.querySelectorAll('.clear'))
  b.onclick = () => {
    const e = $(b.dataset.for)
    e.value = ''
    e.oninput()
    e.focus()
  }
$('swap').onclick = () => {
  const [a, b] = editors
  ;[a.value, b.value] = [b.value, a.value]
  editors.forEach(paint)
  idle()
  run()
}
$('run').onclick = run
for (const id of ['rows', 'budget']) $(id).onchange = () => idle(false)
$('help').onclick = () => $('guide').showModal()
document.addEventListener('keydown', (e) => {
  if ((e.metaKey || e.ctrlKey) && e.key === 'Enter' && !$('guide').open) {
    e.preventDefault()
    run()
  }
})
for (const [name, a, b] of cases) {
  const btn = elem('button', name)
  btn.onclick = () => {
    idle()
    btn.setAttribute('aria-pressed', 'true')
    $('a').value = a
    $('b').value = b
    for (const e of editors) {
      e.scrollTo(0, 0)
      paint(e)
    }
    run()
  }
  $('cases').append(btn)
}
$('cases').querySelector('button').click()
