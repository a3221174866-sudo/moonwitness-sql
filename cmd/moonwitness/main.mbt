///|
fn help() -> Unit {
  let usage =
    #|MoonWitness SQL 0.1.0
    #|  moonwitness [--json | --sql] [--budget N] [--rows N] 'SELECT …' 'SELECT …'
    #|  moonwitness --demo
    #|  moonwitness --eval 'SELECT …' '[{"name":"t","columns":["x"],"rows":[[1]]}]'
    #|--sql emits only a SQLite replay on a hit. No hit exits 1, invalid input exits 2.
    #|Default: 4096 databases, 0..2 rows/table. A miss does not prove equivalence.
  println(usage)
}

///|
fn stop(message : String) -> Unit {
  println(@sql.report_error(message))
  @env.exit(2)
}

///|
#derive(FromJson)
priv struct Input {
  name : String
  columns : Array[String]
  rows : Array[Array[Json]]
}

///|
fn decode(raw : String) -> Array[@sql.Table] raise {
  let input : Array[Input] = @json.from_json(@json.parse(raw))
  input.map(t => {
    let rows : Array[Array[@sql.Cell]] = t.rows.map(r => {
      r.map(v => {
        match v {
          Null => @sql.Null
          String(s) => @sql.Txt(s)
          Number(n, ..) => {
            guard n >= -1000000.0 &&
              n <= 1000000.0 &&
              n.to_int().to_double() == n else {
              raise @sql.Invalid("expected integer within range")
            }
            @sql.Num(n.to_int())
          }
          _ => raise @sql.Invalid("expected integer, text or null")
        }
      })
    })
    @sql.Table::{ name: t.name, columns: t.columns, rows, }
  })
}

///|
fn display(v : @sql.Verdict) -> Unit {
  match v {
    Found(w, b) => {
      println("FOUND · 已找到反例 · 已检查 \{b.checked} 个数据库")
      println(
        "输入行 \{w.start_rows} → \{w.start_rows-w.removed} · 缩减检查 \{w.shrink_checks} 次",
      )
      for t in w.tables {
        println(
          "  " +
          t.name +
          " (" +
          t.columns.join(", ") +
          ") " +
          @json.to_json(t.rows).stringify(),
        )
      }
      println("A  " + @json.to_json(w.original.rows).stringify())
      println("B  " + @json.to_json(w.rewritten.rows).stringify())
      for d in w.delta {
        println(
          "  " +
          @json.to_json(d.row).stringify() +
          " × \{d.before} → \{d.after}",
        )
      }
      println("--sql 可导出 SQLite 复现脚本")
    }
    NotFound(b) => {
      let why = if b.exhausted {
        "已遍历所设有限域"
      } else {
        "已达预算"
      }
      println(
        "NOT FOUND · 有界搜索内未找到反例（\{why}），不构成等价证明。",
      )
      println(
        "已检查 \{b.checked} 个数据库 · 每表 0–\{b.max_rows} 行 · 候选值 " +
        @json.to_json(b.domain).stringify(),
      )
    }
  }
}

///|
fn main {
  let args = @env.args()
  let mut i = 1
  let mut mode = "text"
  let mut budget = 4096
  let mut rows = 2
  let queries = []
  while i < args.length() {
    let flag = args[i]
    i += 1
    match flag {
      "--help" | "-h" => {
        help()
        return
      }
      "--json" | "--sql" | "--eval" => {
        if mode != "text" {
          stop("choose one output mode")
          return
        }
        mode = flag
      }
      "--budget" | "--rows" => {
        guard i < args.length() else {
          stop("missing limit")
          return
        }
        let n = @string.parse_int(args[i]) catch {
          _ => {
            stop("invalid limit")
            return
          }
        }
        i += 1
        if flag == "--budget" {
          budget = n
        } else {
          rows = n
        }
      }
      "--demo" => {
        let base = "SELECT c.id, o.status FROM customers c LEFT JOIN orders o ON c.id = o.customer_id"
        queries.push(base + " AND o.status = 'paid'")
        queries.push(base + " WHERE o.status = 'paid'")
      }
      _ => queries.push(flag)
    }
  }
  guard queries is [a, b] else {
    if args.length() == 1 {
      help()
    } else {
      stop("two inputs required")
    }
    return
  }
  if mode == "--eval" {
    let db = decode(b) catch {
      _ => {
        stop("invalid table JSON or cell")
        return
      }
    }
    let out = @sql.evaluate(a, db) catch {
      @sql.Invalid(s) => {
        stop(s)
        return
      }
    }
    println(@json.to_json(out).stringify())
    return
  }
  let v = @sql.search(a, b, budget~, max_rows=rows) catch {
    @sql.Invalid(s) => {
      stop(s)
      return
    }
  }
  match mode {
    "--json" => println(v.report())
    "--sql" =>
      match v {
        Found(w, _) => println(w.sql)
        NotFound(_) => @env.exit(1)
      }
    _ => display(v)
  }
}
