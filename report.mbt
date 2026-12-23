///|
/// Stable wire format shared by the CLI and the browser. An invalid input
/// is a third state: neither a witness nor a completed search.
pub fn Verdict::report(self : Verdict) -> String {
  let result : Json = match self {
    Found(w, b) =>
      {
        "status": "found",
        "bounds": @json.to_json(b),
        "witness": @json.to_json(w),
      }
    NotFound(b) => { "status": "not_found", "bounds": @json.to_json(b) }
  }
  result.stringify()
}

///|
pub fn report_error(message : String) -> String {
  let result : Json = { "status": "invalid", "message": Json::string(message) }
  result.stringify()
}
