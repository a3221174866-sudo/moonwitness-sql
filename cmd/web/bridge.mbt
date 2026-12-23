// Scalar-only host ABI. No JavaScript imports, file access or database calls.

///|
priv struct Session {
  a : StringBuilder
  b : StringBuilder
  mut result : String
  mut size : Int32
}

///|
let state : Session = {
  a: StringBuilder(),
  b: StringBuilder(),
  result: "",
  size: 0,
}

///|
#export_name("reset")
pub fn reset() -> Unit {
  state.a.reset()
  state.b.reset()
  state.result = ""
  state.size = 0
}

///|
#export_name("push")
pub fn push(side : Int32, cp : Int32) -> Unit {
  if state.size >= 8193 {
    return
  }
  state.size += 1
  if cp < 0 || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) {
    state.size = 8193
    return
  }
  let b = if side == 0 { state.a } else { state.b }
  b.write_char(cp.unsafe_to_char())
}

///|
#export_name("compare")
pub fn compare(budget : Int32, rows : Int32) -> Int32 {
  state.result = if state.size > 8192 {
    @sql.report_error("输入过长或 Unicode 无效")
  } else {
    @sql.search(
      state.a.to_string(),
      state.b.to_string(),
      budget~,
      max_rows=rows,
    ).report() catch {
      @sql.Invalid(s) => @sql.report_error(s)
    }
  }
  state.result.length()
}

///|
#export_name("read")
pub fn read(index : Int32) -> Int32 {
  if index < 0 || index >= state.result.length() {
    -1
  } else {
    state.result[index].to_int()
  }
}
