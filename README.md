# MoonWitness SQL

[![CI](https://github.com/a3221174866-sudo/moonwitness-sql/actions/workflows/ci.yml/badge.svg)](https://github.com/a3221174866-sudo/moonwitness-sql/actions/workflows/ci.yml) · [打开在线演示](https://a3221174866-sudo.github.io/moonwitness-sql/) · [MoonBit 调用示例](examples/basic/main.mbt) · [MIT](LICENSE)

**把 `o.status = 'paid'` 从 `ON` 挪到 `WHERE`，为什么客户少了一个？**

只要一位客户、零张订单就能复现。左连接找不到订单时会把右侧列补成 `NULL`。写在 `ON` 里的条件决定订单能否匹配，客户仍会留下来。挪到 `WHERE` 后，`NULL = 'paid'` 的结果是未知，这一行就被过滤了。

MoonWitness SQL 用纯 MoonBit 搜索能区分两条查询的小型数据库。打开演示，默认就能看到这条消失的记录。展开「查看反例数据」和「对比执行过程」，再点「导出复现 SQL」，就能把同一份输入交给 SQLite 核对。

[![外连接筛选示例。查询 A 保留了客户 1 和空订单状态，B 返回零行。](assets/playground.png)](https://a3221174866-sudo.github.io/moonwitness-sql/)

## 先看结果的边界

| 返回值 | 含义 | 下一步 |
| --- | --- | --- |
| `Found` / `found` | 在推断的表结构下，已经找到结果不同的输入 | 检查数据是否满足业务约束，导出 SQL 复现 |
| `NotFound` / `not_found` | 有界搜索内未找到反例 | 查看实际检查数、候选值和 `exhausted`，必要时扩大边界 |
| `SqlError::Invalid` / `invalid` | 语法、绑定或参数超出支持范围 | 按提示修正输入 |

**即使遍历了整个候选域，也不能证明两条 SQL 在任意数据库上等价。** 工具按列位置、值、类型和出现次数比较，忽略行序、输出列名。相同的两行变成一行，也算差异。

表结构由两侧引用的列共同推断。列可空，无声明类型、主键、唯一键或外键限制。实际业务里的非空、唯一、外键和类型转换规则可能让反例失效。默认不会连接数据库，也无需上传表数据。页面只在浏览器的 Worker 里处理查询，导出的 SQL 可能包含你输入的字面量，分享前请检查。

## 用 Native CLI 复现

安装 [MoonBit 官方工具链](https://www.moonbitlang.com/download) 和 C 编译器。测试环境版本见 [TOOLCHAIN.md](TOOLCHAIN.md)。以下命令在仓库根目录运行。

```sh
git clone https://github.com/a3221174866-sudo/moonwitness-sql.git
cd moonwitness-sql
moon run cmd/moonwitness --target native -- --demo
```

```text
FOUND · 已找到反例 · 已检查 1 个数据库
输入行 4 → 1 · 缩减检查 5 次
  customers (id) [[1]]
  orders (status, customer_id) []
A  [[1,null]]
B  []
  [1,null] × 1 → 0
--sql 可导出 SQLite 复现脚本
```

```sh
# 在新的内存库中回放。-echo 会显示两条查询，即使其中一条没有结果。
moon run cmd/moonwitness --target native -- --demo --sql | sqlite3 -batch -bail -echo -json :memory:

# 让 CI 或其他工具读取 JSON
moon run cmd/moonwitness --target native -- --json --rows 2 --budget 4096 \
  'SELECT city FROM users' 'SELECT DISTINCT city FROM users'

# 用自己给出的数据执行一条受支持的查询
moon run cmd/moonwitness --target native -- --eval \
  'SELECT count(x),count(*) FROM t' '[{"name":"t","columns":["x"],"rows":[[null],[1],[1]]}]'
```

普通模式和 `--json` 完成搜索后退出码为 0，请按报告判断结果。`--sql` 命中时输出脚本，未命中时无输出并退出 1。非法输入退出 2。自动化脚本应检查进程退出码，管道可用 Bash 的 `set -o pipefail`。

## 嵌入 MoonBit 项目

[示例包](examples/basic/moon.pkg) 将 `a3221174866-sudo/moonwitness_sql` 导入为 `@sql`。在本仓库直接执行 `moon run examples/basic --target native` 就能得到可回放脚本。完整签名见 [公开接口](pkg.generated.mbti)。

```moonbit
fn main {
  let result = @sql.search(
    "SELECT count(*) FROM items", "SELECT count(price) FROM items",
  ) catch {
    @sql.Invalid(msg) => {
      println(msg)
      return
    }
  }
  match result {
    Found(w, _) => println(w.sql)
    NotFound(b) =>
      println("No witness in \{b.checked} databases. Equivalence remains open.")
  }
}
```

- `@sql.search(a, b, budget=4096, max_rows=2)` 返回带边界的结果。命中后可读 `w.tables`、`w.delta`、`w.original.trace` 和 `w.sql`。调用 `result.report()` 获取 JSON。
- `@sql.evaluate(sql, tables)` 接受列顺序明确的 `Array[Table]`，表名和列名使用小写。每张表最多 32 行、64 列，每行长度须匹配。整数绝对值最多 1,000,000。这样即使 32 × 32 行自连接再求和，也在 Int32 范围内。

## SQL 范围

| 支持 | 边界 |
| --- | --- |
| `SELECT … FROM`、`DISTINCT`、投影别名 | 明列投影，两边列数相同。输出别名只作展示，歧义引用会报错 |
| 单表、一次 `INNER JOIN` 或 `LEFT [OUTER] JOIN`、自连接 | 使用 `ON`，连接中的列都要带表名或别名前缀 |
| `WHERE`、`HAVING`、括号、`AND`、`OR`、`NOT` | 比较运算、`IS NULL`、`IS NOT NULL`，过滤只保留真值 |
| `GROUP BY` 列、`COUNT(*)`、`COUNT`、`SUM`、`MIN`、`MAX` | 支持单参数聚合内的 `DISTINCT`。非聚合列必须分组。`SUM` 只接受整数与 NULL |
| 整数、单引号文本、`NULL` | 无类型列，整数排在文本前，文本按 UTF-8 字节序比较。单引号写成两个单引号 |

标识符使用英文字母、数字和下划线，首位不能是数字，避开保留字。每条查询最多 4,096 个 UTF-16 单元和 256 个词法单元，条件嵌套深度小于 24，每表最多引用 8 列。暂不支持 `SELECT *`、浮点数、算术、子查询、窗口函数、排序、分页及写操作。请勿把结果外推到其他方言。语义参考 SQLite 的 [SELECT](https://www.sqlite.org/lang_select.html)、[聚合函数](https://www.sqlite.org/lang_aggfunc.html)和[类型规则](https://www.sqlite.org/datatype3.html)。

## 内核怎样找反例

1. [解析](syntax.mbt)与[绑定](bind.mbt)只做一次。列引用编译成输入行里的位置，两条查询共用一套表结构。只有 `COUNT(*)` 之类不引用列的表会补一列 `_unit`。
2. [搜索](search.mbt)默认每表 0 至 2 行，行数上限可选 1 至 3，预算可选 1 至 50,000。基础候选值有 `1`、`NULL`、`0`、`-1` 和空串，还会加入 SQL 字面量及范围内相邻整数。两侧用作 `SUM` 参数的列都排除文本值。
3. 各种表行数组合轮流取样，先试全 1，再按改动单元格数量从少到多枚举。计数按有序赋值计算，互换两行也可能计两次。单列、五个候选值、最多两行时，总数为 1 + 5 + 25 = 31。`exhausted` 表示未命中时是否走完所设候选域。
4. [执行器](engine.mbt)分开表示空值和谓词的未知状态。先连接并补空，再过滤、分组、投影和去重。比较时将每行映射到出现次数。
5. 命中后反复尝试删除输入行。最后单独删除任意一行都会让当前差异消失。这只保证逐行不可再删，不保证全局最小。缩减检查单独计数。[导出器](replay.mbt)从语法树重新生成带引号的查询、临时表和事务，丢弃用户注释。

## 构建、测试与测量

```sh
# 浏览器版需要支持 Wasm-GC 和 Web Worker 的浏览器
moon build cmd/web --target wasm-gc --release
node scripts/bundle.mjs
# 双击 dist/index.html，或在本机通过 HTTP 打开
python3 -m http.server 8080 --bind 127.0.0.1 --directory dist
```

```sh
# 完整验证需要 Bash、Node.js 24、C 编译器和带 -json 的 SQLite CLI
bash scripts/verify.sh
moon coverage analyze -p a3221174866-sudo/moonwitness_sql -- -f summary
node scripts/bench.mjs
```

- [CI](.github/workflows/ci.yml) 检查格式和警告，构建四个目标，在 Wasm、Wasm-GC、JS、Native 上以调试和发布配置运行同一批 25 项测试，再执行示例、验证网页和打包。主分支通过后只把单文件演示发布到 Pages。
- [独立对照脚本](scripts/check-sqlite.mjs) 将 86 条查询分别跑在 5 组构造的边界数据上。使用本机 SQLite 3.54.0 时，430 次结果比较均通过。另测 18 对查询，逐对核对 Native 与 Wasm 报告、SQLite 执行原查询和导出脚本的结果，并完成 25 次逐行删除检查。CI 使用运行器安装的 SQLite，版本随日志输出。
- [网页检查](scripts/check-bundle.mjs) 直接读取成品 HTML 内的 Worker 和 Wasm。JS 负责编辑器、渲染、消息传递、打包和测试，SQL 逻辑全部在 MoonBit 中。Wasm-GC 模块无宿主导入。
- [基准脚本](scripts/bench.mjs) 在 Node.js 中复用已加载的 Wasm 实例。每组预热 10 次、测量 51 次，输出中位数与 P95，包含输入传输、搜索、缩减和结果解码，不含网页渲染与启动时间。

## AI 协作开发复盘

项目发起人确定了要查的 SQL 改写、独立复核方式和双端交付目标。Codex 参与了架构设计、实现、测试和调试。把解析、执行、搜索和导出放在同一个 MoonBit 库里，能让 CLI 和网页复用同一份反例，再让独立 SQLite 进程执行原查询，检查两端可能共有的错误。

两处修正尤其有用。第一，测试把 `O'Brien` 和 `🦊` 放到同一列，暴露了原先的字节比较与 SQLite 文本排序不一致，随后改为 UTF-8 字典序并保留回归测试。第二，旧版按固定列顺序枚举，在 4,096 次检查内仍没试到右表末列的状态变化。改为优先改动少数单元格后，针对 [这组 paid / open 查询](scripts/bench.mjs)，第 157 次就命中了。这个数字只描述该组输入，其他查询可能用尽预算。

项目采用 [MIT 许可证](LICENSE)。同名相近的 [hhkaikk/MoonWitness](https://github.com/hhkaikk/MoonWitness) 面向 JSON Schema 兼容性，两个项目独立开发。
