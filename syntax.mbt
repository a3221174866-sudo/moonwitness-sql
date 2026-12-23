// Scalars never use floating point. A NULL value and an unknown predicate have
// different types, so a WHERE filter cannot coerce either to a host boolean.

///|
#derive(Eq, Hash)
pub(all) enum Cell {
  Null
  Num(Int32)
  Txt(String)
}

///|
pub impl ToJson for Cell with fn to_json(self) {
  match self {
    Null => Json::null()
    Num(n) => Json::number(n.to_double())
    Txt(s) => Json::string(s)
  }
}

///|
pub(all) suberror SqlError {
  Invalid(String)
}

///|
#derive(Eq)
priv enum Expr {
  Col(String, String)
  Lit(Cell)
  Agg(String, Bool, Expr?)
}

///|
priv enum Pred {
  Compare(String, Expr, Expr)
  IsNull(Expr, Bool)
  Neg(Pred)
  Both(Pred, Pred)
  Either(Pred, Pred)
}

///|
priv struct Source {
  name : String
  tag : String
}

///|
priv struct Query {
  fields : Array[Expr]
  labels : Array[String]
  display_only : Array[String]
  distinct : Bool
  base : Source
  join : (Bool, Source, Pred)?
  filter : Pred?
  keys : Array[Expr]
  having : Pred?
}

///|
priv struct Parser {
  tokens : Array[String]
  mut pos : Int32
}

///|
fn lex(sql : String) -> Array[String] raise SqlError {
  guard sql.length() <= 4096 && !sql.contains_char('\u0000') else {
    raise Invalid("SQL 超过 4096 个 UTF-16 单元或包含 NUL")
  }
  let cs = sql.to_array()
  let n = cs.length()
  let out = []
  let mut i = 0
  while i < n {
    let c = cs[i]
    let start = i
    i += 1
    if c.is_ascii_whitespace() {
      continue
    } else if c == '-' && i < n && cs[i] == '-' {
      while i < n && cs[i] != '\n' {
        i += 1
      }
      continue
    } else if c == '/' && i < n && cs[i] == '*' {
      i += 1
      while i + 1 < n && !(cs[i] == '*' && cs[i + 1] == '/') {
        i += 1
      }
      guard i + 1 < n else { raise Invalid("未闭合的块注释") }
      i += 2
      continue
    } else if c == '\'' {
      let mut closed = false
      while i < n {
        let ch = cs[i]
        i += 1
        if ch == '\'' {
          if i < n && cs[i] == '\'' {
            i += 1
          } else {
            closed = true
            break
          }
        }
      }
      guard closed else {
        raise Invalid("未闭合的字符串，需要单引号")
      }
      out.push(String::from_array(cs[start:i]))
    } else if c.is_ascii_alphabetic() || c == '_' {
      while i < n &&
            (
              cs[i].is_ascii_alphabetic() ||
              cs[i].is_ascii_digit() ||
              cs[i] == '_'
            ) {
        i += 1
      }
      out.push(String::from_array(cs[start:i]).to_lower())
    } else if c.is_ascii_digit() {
      while i < n && cs[i].is_ascii_digit() {
        i += 1
      }
      guard i == n || !(cs[i].is_ascii_alphabetic() || cs[i] == '_') else {
        raise Invalid("非法数字")
      }
      out.push(String::from_array(cs[start:i]))
    } else if i < n &&
      ((c == '<' && cs[i] == '>') || ("<>=!".contains_char(c) && cs[i] == '=')) {
      i += 1
      out.push(String::from_array(cs[start:i]))
    } else if "(),;.*=<>-".contains_char(c) {
      out.push(c.to_string())
    } else {
      raise Invalid("不支持字符 \{c}（位置 \{start + 1}）")
    }
    guard out.length() <= 256 else {
      raise Invalid("单条 SQL 最多 256 个词法单元")
    }
  }
  out.push("")
  out
}

///|
fn Parser::peek(p : Parser) -> String {
  p.tokens[p.pos]
}

///|
fn Parser::take(p : Parser, word : String) -> Bool {
  if p.peek() != word {
    return false
  }
  p.pos += 1
  true
}

///|
fn Parser::need(p : Parser, word : String) -> Unit raise SqlError {
  guard p.take(word) else {
    raise Invalid(
      "第 \{p.pos+1} 个词应为 \{word}，实际为「\{p.peek()}」",
    )
  }
}

///|
fn is_ident(s : String) -> Bool {
  if s == "" || !(s[0].to_int() >= 97 || s[0].to_int() == 95) {
    return false
  }
  match s {
    "select"
    | "distinct"
    | "from"
    | "as"
    | "where"
    | "group"
    | "by"
    | "having"
    | "on"
    | "join"
    | "inner"
    | "left"
    | "outer"
    | "right"
    | "full"
    | "cross"
    | "natural"
    | "using"
    | "and"
    | "or"
    | "is"
    | "not"
    | "null"
    | "in"
    | "like"
    | "order"
    | "limit"
    | "offset"
    | "union"
    | "all"
    | "except"
    | "intersect"
    | "case"
    | "when"
    | "then"
    | "else"
    | "end"
    | "true"
    | "false"
    | "between"
    | "current_timestamp"
    | "current_time"
    | "current_date"
    | "collate"
    | "exists"
    | "rowid"
    | "oid"
    | "_rowid_"
    | "indexed"
    | "filter"
    | "over"
    | "window"
    | "insert"
    | "delete"
    | "update"
    | "drop"
    | "create"
    | "alter"
    | "default"
    | "index"
    | "primary"
    | "unique"
    | "constraint"
    | "foreign"
    | "check"
    | "references"
    | "set"
    | "into"
    | "table"
    | "values"
    | "nulls"
    | "returning"
    | "asc"
    | "desc"
    | "with" => false
    _ => true
  }
}

///|
fn Parser::ident(p : Parser) -> String raise SqlError {
  let word = p.peek()
  guard is_ident(word) else {
    raise Invalid("第 \{p.pos+1} 个词需要普通标识符「\{word}」")
  }
  p.pos += 1
  word
}

///|
fn Parser::alias_name(p : Parser, fallback : String) -> String raise SqlError {
  if p.take("as") || is_ident(p.peek()) {
    p.ident()
  } else {
    fallback
  }
}

///|
fn Parser::source(p : Parser) -> Source raise SqlError {
  let name = p.ident()
  guard !name.has_prefix("sqlite_") else {
    raise Invalid("不允许 sqlite_ 系统表")
  }
  { name, tag: p.alias_name(name), }
}

///|
fn Parser::expr(p : Parser, agg : Bool) -> Expr raise SqlError {
  if p.take("null") {
    return Lit(Null)
  }
  let neg = p.take("-")
  let t = p.peek()
  if neg || (t != "" && t[0].to_int() >= 48 && t[0].to_int() <= 57) {
    let i = @string.parse_int(t, radix=10) catch {
      _ => raise Invalid("需要十进制整数")
    }
    guard i >= 0 && i <= 1000000 && t != "" && t[0].to_int() >= 48 else {
      raise Invalid("整数绝对值上限为 1000000")
    }
    p.pos += 1
    return Lit(Num(if neg { -i } else { i }))
  }
  if t.has_prefix("'") {
    p.pos += 1
    return Lit(
      Txt(t[1:t.length() - 1].to_owned().replace_all(old="''", new="'")),
    )
  }
  let id = p.ident()
  if p.take("(") {
    guard agg && ["count", "min", "max", "sum"].contains(id) else {
      raise Invalid(
        "这里不支持函数 \{id}，聚合只用于 SELECT 或 HAVING",
      )
    }
    let unique = p.take("distinct")
    let arg = if p.take("*") {
      guard id == "count" && !unique else {
        raise Invalid("只有 COUNT(*) 可使用星号")
      }
      None
    } else {
      Some(p.expr(false))
    }
    p.need(")")
    return Agg(id, unique, arg)
  }
  if p.take(".") {
    Col(id, p.ident())
  } else {
    Col("", id)
  }
}

///|
fn Parser::factor(p : Parser, agg : Bool, depth : Int32) -> Pred raise SqlError {
  guard depth < 24 else { raise Invalid("条件嵌套过深") }
  if p.take("not") {
    return Neg(p.factor(agg, depth + 1))
  }
  if p.take("(") {
    let x = p.disjunction(agg, depth + 1)
    p.need(")")
    return x
  }
  let l = p.expr(agg)
  if p.take("is") {
    let neg = p.take("not")
    p.need("null")
    return IsNull(l, neg)
  }
  let op = p.peek()
  guard ["=", "==", "<>", "!=", "<", ">", "<=", ">="].contains(op) else {
    raise Invalid("需要比较运算符或 IS [NOT] NULL，遇到「\{op}」")
  }
  p.pos += 1
  Compare(op, l, p.expr(agg))
}

///|
fn Parser::conjunction(
  p : Parser,
  agg : Bool,
  d : Int32,
) -> Pred raise SqlError {
  let mut x = p.factor(agg, d)
  while p.take("and") {
    x = Both(x, p.factor(agg, d))
  }
  x
}

///|
fn Parser::disjunction(
  p : Parser,
  agg : Bool,
  d : Int32,
) -> Pred raise SqlError {
  let mut x = p.conjunction(agg, d)
  while p.take("or") {
    x = Either(x, p.conjunction(agg, d))
  }
  x
}

///|
fn parse(sql : String) -> Query raise SqlError {
  let p : Parser = { tokens: lex(sql), pos: 0, }
  p.need("select")
  let distinct = p.take("distinct")
  let fields = []
  let labels = []
  let display_only = []
  while true {
    let e = p.expr(true)
    fields.push(e)
    let fallback = match e {
      Col(_, c) => c
      Lit(_) => "expr"
      Agg(op, _, _) => op
    }
    let before = p.pos
    let label = p.alias_name(fallback)
    if p.pos > before {
      match e {
        Col(_, c) if c == label => ()
        _ => display_only.push(label)
      }
    }
    labels.push(label)
    if !p.take(",") {
      break
    }
  }
  p.need("from")
  let base = p.source()
  let left = p.take("left")
  if left {
    ignore(p.take("outer"))
  }
  let join = if left || p.take("inner") || p.peek() == "join" {
    p.need("join")
    let rhs = p.source()
    guard rhs.tag != base.tag else { raise Invalid("表别名重复") }
    p.need("on")
    Some((left, rhs, p.disjunction(false, 0)))
  } else {
    None
  }
  let filter = if p.take("where") {
    Some(p.disjunction(false, 0))
  } else {
    None
  }
  let keys = []
  if p.take("group") {
    p.need("by")
    while true {
      let k = p.expr(false)
      guard k is Col(_, _) else { raise Invalid("GROUP BY 只支持列名") }
      keys.push(k)
      if !p.take(",") {
        break
      }
    }
  }
  let having = if p.take("having") {
    Some(p.disjunction(true, 0))
  } else {
    None
  }
  ignore(p.take(";"))
  guard p.peek() == "" else {
    raise Invalid("不支持的子句或多条语句「\{p.peek()}」")
  }
  { fields, labels, display_only, distinct, base, join, filter, keys, having, }
}
