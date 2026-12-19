// RFC 6901 JSON Pointer parser and RFC 6902 structural helpers

fn unescape_token(raw : String) -> String? {
  let sb = StringBuilder()
  let n = raw.length()
  let mut i = 0
  while i < n {
    let ch = raw.code_unit_at(i).to_int()
    if ch == 0x7E { // '~'
      if i + 1 >= n {
        return None
      }
      let next = raw.code_unit_at(i + 1).to_int()
      if next == 0x30 { // '0' -> '~'
        sb.write_char('~')
        i = i + 2
      } else if next == 0x31 { // '1' -> '/'
        sb.write_char('/')
        i = i + 2
      } else {
        return None
      }
    } else {
      sb.write_char(Int::unsafe_to_char(ch))
      i = i + 1
    }
  }
  Some(sb.to_string())
}

pub fn parse_json_pointer(ptr : String) -> Array[String]? {
  if ptr.length() == 0 {
    return Some([])
  }
  if ptr.code_unit_at(0).to_int() != 0x2F { // '/'
    return None
  }
  let tokens : Array[String] = []
  let n = ptr.length()
  let mut start = 1
  let mut i = 1
  while i <= n {
    if i == n || ptr.code_unit_at(i).to_int() == 0x2F {
      let raw = ptr.unsafe_substring(start=start, end=i)
      match unescape_token(raw) {
        Some(tok) => tokens.push(tok)
        None => return None
      }
      start = i + 1
    }
    i = i + 1
  }
  Some(tokens)
}

// RFC 6901 Section 4 array index: "0" or [1-9][0-9]*
pub fn parse_array_index(tok : String) -> Int? {
  let n = tok.length()
  if n == 0 {
    return None
  }
  if n == 1 && tok.code_unit_at(0).to_int() == 0x30 {
    return Some(0)
  }
  let first = tok.code_unit_at(0).to_int()
  if first < 0x31 || first > 0x39 {
    return None
  }
  let mut val = first - 0x30
  for i = 1; i < n; i = i + 1 {
    let c = tok.code_unit_at(i).to_int()
    if c < 0x30 || c > 0x39 {
      return None
    }
    val = val * 10 + (c - 0x30)
    if val > 1000000 {
      return None
    }
  }
  Some(val)
}

pub fn is_proper_prefix(a : Array[String], b : Array[String]) -> Bool {
  if a.length() >= b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

pub fn clone_json(v : Json) -> Json {
  match v {
    Null => Json::null()
    True => Json::boolean(true)
    False => Json::boolean(false)
    Number(n, repr~) => Json::number(n, repr?)
    String(s) => Json::string(s)
    Array(arr) => {
      let out : Array[Json] = []
      for i = 0; i < arr.length(); i = i + 1 {
        out.push(clone_json(arr[i]))
      }
      Json::array(out)
    }
    Object(obj) => {
      let out : Map[String, Json] = Map([])
      obj.each(fn(k, val) { out.set(k, clone_json(val)) })
      Json::object(out)
    }
  }
}

pub fn json_equal(a : Json, b : Json) -> Bool {
  match (a, b) {
    (Null, Null) => true
    (True, True) => true
    (False, False) => true
    (Number(x, ..), Number(y, ..)) => x == y
    (String(x), String(y)) => x == y
    (Array(xs), Array(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !json_equal(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    (Object(ox), Object(oy)) => {
      if ox.length() != oy.length() {
        return false
      }
      let mut same = true
      ox.each(fn(k, vx) {
        if same {
          match oy.get(k) {
            Some(vy) => if !json_equal(vx, vy) { same = false }
            None => same = false
          }
        }
      })
      same
    }
    _ => false
  }
}
