// WasmGC JSON value representation, @json.parse bridge, jq total order, polymorphic ops, and hashing

priv suberror JqError {
  TypeErr(String)
  DivByZero
  IndexErr(String)
  UserErr(String)
  UnknownFunc(String)
  ParseErr(Int, String)
  LimitReached
}

priv enum JVal {
  JNull
  JBool(Bool)
  JNum(Double)
  JStr(String)
  JArr(Array[JVal])
  JObj(Array[(String, JVal)])
}

fn from_core_json(v : Json) -> JVal {
  match v {
    Null => JNull
    True => JBool(true)
    False => JBool(false)
    Number(n, ..) => JNum(n)
    String(s) => JStr(s)
    Array(xs) => {
      let out : Array[JVal] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(from_core_json(xs[i]))
      }
      JArr(out)
    }
    Object(m) => {
      let keys : Array[String] = []
      m.each(fn(k, _val) { keys.push(k) })
      keys.sort()
      let entries : Array[(String, JVal)] = []
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        match m.get(k) {
          Some(val) => entries.push((k, from_core_json(val)))
          None => ()
        }
      }
      JObj(entries)
    }
  }
}

fn parse_json_doc(src : String) -> JVal raise JqError {
  let parsed = try @json.parse(src) catch {
    _ => raise ParseErr(0, "invalid JSON document")
  }
  from_core_json(parsed)
}

fn JVal::is_truthy(self : JVal) -> Bool {
  match self {
    JNull | JBool(false) => false
    _ => true
  }
}

fn JVal::type_name(self : JVal) -> String {
  match self {
    JNull => "null"
    JBool(_) => "boolean"
    JNum(_) => "number"
    JStr(_) => "string"
    JArr(_) => "array"
    JObj(_) => "object"
  }
}

fn JVal::type_rank(self : JVal) -> Int {
  match self {
    JNull => 0
    JBool(false) => 1
    JBool(true) => 2
    JNum(_) => 3
    JStr(_) => 4
    JArr(_) => 5
    JObj(_) => 6
  }
}

fn jobj_get(entries : Array[(String, JVal)], key : String) -> JVal? {
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    if k == key {
      return Some(v)
    }
  }
  None
}

fn jobj_set_clone(entries : Array[(String, JVal)], key : String, val : JVal) -> Array[(String, JVal)] {
  let out : Array[(String, JVal)] = []
  let mut replaced = false
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    if k == key {
      out.push((k, val))
      replaced = true
    } else {
      out.push((k, v))
    }
  }
  if !replaced {
    out.push((key, val))
  }
  out
}

fn jobj_del_clone(entries : Array[(String, JVal)], key : String) -> Array[(String, JVal)] {
  let out : Array[(String, JVal)] = []
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    if k != key {
      out.push((k, v))
    }
  }
  out
}

fn jval_compare(a : JVal, b : JVal) -> Int {
  let ra = a.type_rank()
  let rb = b.type_rank()
  if ra != rb {
    return if ra < rb { -1 } else { 1 }
  }
  match (a, b) {
    (JNull, JNull) => 0
    (JBool(_), JBool(_)) => 0
    (JNum(x), JNum(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (JStr(x), JStr(y)) => x.compare(y)
    (JArr(xs), JArr(ys)) => {
      let n = if xs.length() < ys.length() { xs.length() } else { ys.length() }
      for i = 0; i < n; i = i + 1 {
        let c = jval_compare(xs[i], ys[i])
        if c != 0 {
          return c
        }
      }
      if xs.length() < ys.length() { -1 } else if xs.length() > ys.length() { 1 } else { 0 }
    }
    (JObj(xs), JObj(ys)) => {
      let n = if xs.length() < ys.length() { xs.length() } else { ys.length() }
      for i = 0; i < n; i = i + 1 {
        let (kx, vx) = xs[i]
        let (ky, vy) = ys[i]
        let kc = kx.compare(ky)
        if kc != 0 {
          return kc
        }
        let vc = jval_compare(vx, vy)
        if vc != 0 {
          return vc
        }
      }
      if xs.length() < ys.length() { -1 } else if xs.length() > ys.length() { 1 } else { 0 }
    }
    _ => 0
  }
}

fn jval_equals(a : JVal, b : JVal) -> Bool {
  jval_compare(a, b) == 0
}

fn jval_to_display_str(v : JVal) -> String {
  match v {
    JStr(s) => s
    JNull => "null"
    JBool(true) => "true"
    JBool(false) => "false"
    JNum(n) => {
      let iv = n.to_int64()
      if iv.to_double() == n {
        iv.to_string()
      } else {
        let scaled = (n * 1000.0).round().to_int64()
        let whole = scaled / 1000L
        let frac_abs = if scaled < 0L { -(scaled % 1000L) } else { scaled % 1000L }
        whole.to_string() + "." + frac_abs.to_string()
      }
    }
    JArr(xs) => {
      let sb = StringBuilder(capacity=32)
      sb.write_char('[')
      for i = 0; i < xs.length(); i = i + 1 {
        if i > 0 {
          sb.write_char(',')
        }
        sb.write_string(jval_to_display_str(xs[i]))
      }
      sb.write_char(']')
      sb.to_string()
    }
    JObj(entries) => {
      let sb = StringBuilder(capacity=32)
      sb.write_char('{')
      for i = 0; i < entries.length(); i = i + 1 {
        if i > 0 {
          sb.write_char(',')
        }
        let (k, val) = entries[i]
        sb.write_char('"')
        sb.write_string(k)
        sb.write_string("\":")
        sb.write_string(jval_to_display_str(val))
      }
      sb.write_char('}')
      sb.to_string()
    }
  }
}

fn jq_add(a : JVal, b : JVal) -> JVal raise JqError {
  match (a, b) {
    (JNull, x) => x
    (x, JNull) => x
    (JNum(x), JNum(y)) => JNum(x + y)
    (JStr(x), JStr(y)) => JStr(x + y)
    (JArr(xs), JArr(ys)) => {
      let out : Array[JVal] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(xs[i])
      }
      for i = 0; i < ys.length(); i = i + 1 {
        out.push(ys[i])
      }
      JArr(out)
    }
    (JObj(xs), JObj(ys)) => {
      let mut out : Array[(String, JVal)] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(xs[i])
      }
      for i = 0; i < ys.length(); i = i + 1 {
        let (k, v) = ys[i]
        out = jobj_set_clone(out, k, v)
      }
      JObj(out)
    }
    _ => raise TypeErr("cannot add " + a.type_name() + " and " + b.type_name())
  }
}

fn jq_sub(a : JVal, b : JVal) -> JVal raise JqError {
  match (a, b) {
    (JNum(x), JNum(y)) => JNum(x - y)
    (JArr(xs), JArr(ys)) => {
      let out : Array[JVal] = []
      for i = 0; i < xs.length(); i = i + 1 {
        let mut found = false
        for j = 0; j < ys.length(); j = j + 1 {
          if jval_equals(xs[i], ys[j]) {
            found = true
            break
          }
        }
        if !found {
          out.push(xs[i])
        }
      }
      JArr(out)
    }
    _ => raise TypeErr("cannot subtract " + a.type_name() + " and " + b.type_name())
  }
}

fn jq_deep_merge(xs : Array[(String, JVal)], ys : Array[(String, JVal)]) -> JVal {
  let mut out : Array[(String, JVal)] = []
  for i = 0; i < xs.length(); i = i + 1 {
    out.push(xs[i])
  }
  for i = 0; i < ys.length(); i = i + 1 {
    let (k, vy) = ys[i]
    match jobj_get(out, k) {
      Some(JObj(ox)) =>
        match vy {
          JObj(oy) => out = jobj_set_clone(out, k, jq_deep_merge(ox, oy))
          _ => out = jobj_set_clone(out, k, vy)
        }
      _ => out = jobj_set_clone(out, k, vy)
    }
  }
  JObj(out)
}

fn jq_mul(a : JVal, b : JVal) -> JVal raise JqError {
  match (a, b) {
    (JNum(x), JNum(y)) => JNum(x * y)
    (JStr(s), JNum(n)) | (JNum(n), JStr(s)) => {
      let reps = n.to_int()
      if reps <= 0 {
        return JNull
      }
      let sb = StringBuilder(capacity=s.length() * reps)
      for _i = 0; _i < reps; _i = _i + 1 {
        sb.write_string(s)
      }
      JStr(sb.to_string())
    }
    (JObj(xs), JObj(ys)) => jq_deep_merge(xs, ys)
    _ => raise TypeErr("cannot multiply")
  }
}

fn jq_div(a : JVal, b : JVal) -> JVal raise JqError {
  match (a, b) {
    (JNum(x), JNum(y)) => {
      if y == 0.0 {
        raise DivByZero
      }
      JNum(x / y)
    }
    (JStr(s), JStr(sep)) => {
      let parts = jq_str_split(s, sep)
      let out : Array[JVal] = []
      for i = 0; i < parts.length(); i = i + 1 {
        out.push(JStr(parts[i]))
      }
      JArr(out)
    }
    _ => raise TypeErr("cannot divide")
  }
}

fn jq_mod(a : JVal, b : JVal) -> JVal raise JqError {
  match (a, b) {
    (JNum(x), JNum(y)) => {
      let yi = y.to_int64()
      if yi == 0L {
        raise DivByZero
      }
      JNum((x.to_int64() % yi).to_double())
    }
    _ => raise TypeErr("cannot modulo")
  }
}

fn jq_str_slice(s : String, start : Int, end : Int) -> String {
  let lo = if start < 0 { 0 } else if start > s.length() { s.length() } else { start }
  let hi = if end < lo { lo } else if end > s.length() { s.length() } else { end }
  let sb = StringBuilder(capacity=hi - lo)
  for i = lo; i < hi; i = i + 1 {
    sb.write_char(Int::unsafe_to_char(s.code_unit_at(i).to_int()))
  }
  sb.to_string()
}

fn jq_str_split(s : String, sep : String) -> Array[String] {
  let out : Array[String] = []
  let slen = sep.length()
  if slen == 0 {
    for i = 0; i < s.length(); i = i + 1 {
      out.push(jq_str_slice(s, i, i + 1))
    }
    return out
  }
  let mut start = 0
  let mut i = 0
  while i + slen <= s.length() {
    let mut ok = true
    for j = 0; j < slen; j = j + 1 {
      if s.code_unit_at(i + j) != sep.code_unit_at(j) {
        ok = false
        break
      }
    }
    if ok {
      out.push(jq_str_slice(s, start, i))
      i = i + slen
      start = i
    } else {
      i = i + 1
    }
  }
  out.push(jq_str_slice(s, start, s.length()))
  out
}

fn jq_starts_with(s : String, pfx : String) -> Bool {
  if pfx.length() > s.length() {
    return false
  }
  for i = 0; i < pfx.length(); i = i + 1 {
    if s.code_unit_at(i) != pfx.code_unit_at(i) {
      return false
    }
  }
  true
}

fn jq_ends_with(s : String, sfx : String) -> Bool {
  if sfx.length() > s.length() {
    return false
  }
  let off = s.length() - sfx.length()
  for i = 0; i < sfx.length(); i = i + 1 {
    if s.code_unit_at(off + i) != sfx.code_unit_at(i) {
      return false
    }
  }
  true
}

fn jq_contains(a : JVal, b : JVal) -> Bool {
  match (a, b) {
    (JStr(sa), JStr(sb)) => {
      if sb.length() == 0 {
        return true
      }
      if sb.length() > sa.length() {
        return false
      }
      for i = 0; i <= sa.length() - sb.length(); i = i + 1 {
        let mut ok = true
        for j = 0; j < sb.length(); j = j + 1 {
          if sa.code_unit_at(i + j) != sb.code_unit_at(j) {
            ok = false
            break
          }
        }
        if ok {
          return true
        }
      }
      false
    }
    (JArr(xs), JArr(ys)) => {
      for j = 0; j < ys.length(); j = j + 1 {
        let mut matched = false
        for i = 0; i < xs.length(); i = i + 1 {
          if jq_contains(xs[i], ys[j]) {
            matched = true
            break
          }
        }
        if !matched {
          return false
        }
      }
      true
    }
    (JObj(xs), JObj(ys)) => {
      for j = 0; j < ys.length(); j = j + 1 {
        let (ky, vy) = ys[j]
        match jobj_get(xs, ky) {
          Some(vx) => if !jq_contains(vx, vy) { return false }
          None => return false
        }
      }
      true
    }
    _ => jval_equals(a, b)
  }
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn hash_str(h_in : UInt64, s : String) -> UInt64 {
  let mut h = mix64(h_in, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    h = mix64(h, s.code_unit_at(i).to_uint64())
  }
  h
}

fn hash_jval(h_in : UInt64, v : JVal) -> UInt64 {
  match v {
    JNull => mix64(h_in, 0x11UL)
    JBool(false) => mix64(h_in, 0x22UL)
    JBool(true) => mix64(h_in, 0x33UL)
    JNum(d) => {
      // Quantize to 1e-4 to ensure exact bit stability across platforms while preserving precision
      let q = (d * 10000.0).round().to_int64().reinterpret_as_uint64()
      mix64(mix64(h_in, 0x44UL), q)
    }
    JStr(s) => hash_str(mix64(h_in, 0x55UL), s)
    JArr(xs) => {
      let mut h = mix64(mix64(h_in, 0x66UL), xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        h = hash_jval(h, xs[i])
      }
      h
    }
    JObj(entries) => {
      let mut h = mix64(mix64(h_in, 0x77UL), entries.length().to_uint64())
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, val) = entries[i]
        h = hash_str(h, k)
        h = hash_jval(h, val)
      }
      h
    }
  }
}
