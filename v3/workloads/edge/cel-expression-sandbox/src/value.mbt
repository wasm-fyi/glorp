// Tagged WasmGC runtime values, CEL helpers (CIDR, Duration, Timestamp, Semver, Glob/Regex), and hashing

priv suberror CelRuntimeError {
  NoSuchField(String)
  NoSuchKey(String)
  NoSuchIdent(String)
  DivisionByZero
  IndexOutOfBounds(Int)
  TypeMismatch(String)
  NoSuchOverload(String)
  InvalidArgument(String)
}

// Small tagged enum values (compile to WasmGC i31ref / struct refs) + rich composite values
priv enum SmallTag {
  TagNull
  TagFalse
  TagTrue
}

priv enum CelVal {
  VSmall(SmallTag)
  VInt(Int64)
  VUint(UInt64)
  VDouble(Double)
  VString(String)
  VBytes(Array[Byte])
  VTimestamp(Int64) // Unix seconds
  VDuration(Int64)  // Milliseconds
  VList(Array[CelVal])
  VMap(@hashmap.HashMap[String, CelVal])
  VMessage(String, @hashmap.HashMap[String, CelVal])
}

fn cel_null() -> CelVal {
  VSmall(TagNull)
}

fn cel_bool(b : Bool) -> CelVal {
  VSmall(if b { TagTrue } else { TagFalse })
}

fn CelVal::as_bool(self : CelVal) -> Bool raise CelRuntimeError {
  match self {
    VSmall(TagTrue) => true
    VSmall(TagFalse) => false
    _ => raise TypeMismatch("expected bool")
  }
}

fn CelVal::as_int(self : CelVal) -> Int64 raise CelRuntimeError {
  match self {
    VInt(n) => n
    _ => raise TypeMismatch("expected int")
  }
}

fn CelVal::as_string(self : CelVal) -> String raise CelRuntimeError {
  match self {
    VString(s) => s
    _ => raise TypeMismatch("expected string")
  }
}

fn cel_equals(a : CelVal, b : CelVal) -> Bool {
  match (a, b) {
    (VSmall(TagNull), VSmall(TagNull)) => true
    (VSmall(TagTrue), VSmall(TagTrue)) => true
    (VSmall(TagFalse), VSmall(TagFalse)) => true
    (VInt(x), VInt(y)) => x == y
    (VUint(x), VUint(y)) => x == y
    (VInt(x), VUint(y)) => x >= 0L && x.reinterpret_as_uint64() == y
    (VUint(x), VInt(y)) => y >= 0L && x == y.reinterpret_as_uint64()
    (VDouble(x), VDouble(y)) => x == y
    (VInt(x), VDouble(y)) => x.to_double() == y
    (VDouble(x), VInt(y)) => x == y.to_double()
    (VString(x), VString(y)) => x == y
    (VTimestamp(x), VTimestamp(y)) => x == y
    (VDuration(x), VDuration(y)) => x == y
    (VBytes(x), VBytes(y)) => {
      if x.length() != y.length() {
        return false
      }
      for i = 0; i < x.length(); i = i + 1 {
        if x[i] != y[i] {
          return false
        }
      }
      true
    }
    (VList(xs), VList(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !cel_equals(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

fn cel_compare(a : CelVal, b : CelVal) -> Int raise CelRuntimeError {
  match (a, b) {
    (VInt(x), VInt(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (VUint(x), VUint(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (VDouble(x), VDouble(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (VInt(x), VDouble(y)) => {
      let xd = x.to_double()
      if xd < y { -1 } else if xd > y { 1 } else { 0 }
    }
    (VDouble(x), VInt(y)) => {
      let yd = y.to_double()
      if x < yd { -1 } else if x > yd { 1 } else { 0 }
    }
    (VString(x), VString(y)) => x.compare(y)
    (VTimestamp(x), VTimestamp(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (VDuration(x), VDuration(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (VSmall(TagFalse), VSmall(TagTrue)) => -1
    (VSmall(TagTrue), VSmall(TagFalse)) => 1
    (VSmall(TagFalse), VSmall(TagFalse)) | (VSmall(TagTrue), VSmall(TagTrue)) => 0
    _ => raise NoSuchOverload("incompatible types for comparison")
  }
}

// Parse CEL duration string e.g. "1h30m", "500ms", "45s", "2m10s" -> milliseconds
fn parse_cel_duration(s : String) -> Int64 raise CelRuntimeError {
  let len = s.length()
  if len == 0 {
    raise InvalidArgument("empty duration")
  }
  let mut i = 0
  let mut neg = false
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    i = 1
  }
  let mut total_ms : Int64 = 0L
  let mut any = false
  while i < len {
    let mut val : Int64 = 0L
    let mut digits = 0
    while i < len && is_ascii_digit(s.code_unit_at(i).to_int()) {
      val = val * 10L + (s.code_unit_at(i).to_int() - 48).to_int64()
      i = i + 1
      digits = digits + 1
    }
    if digits == 0 || i >= len {
      raise InvalidArgument("bad duration")
    }
    any = true
    let u0 = s.code_unit_at(i).to_int()
    if u0 == 109 && i + 1 < len && s.code_unit_at(i + 1).to_int() == 115 {
      // "ms"
      total_ms = total_ms + val
      i = i + 2
    } else if u0 == 115 {
      // "s"
      total_ms = total_ms + val * 1000L
      i = i + 1
    } else if u0 == 109 {
      // "m"
      total_ms = total_ms + val * 60000L
      i = i + 1
    } else if u0 == 104 {
      // "h"
      total_ms = total_ms + val * 3600000L
      i = i + 1
    } else {
      raise InvalidArgument("unknown duration unit")
    }
  }
  if !any {
    raise InvalidArgument("invalid duration")
  }
  if neg { -total_ms } else { total_ms }
}

// Parse RFC3339 timestamp "YYYY-MM-DDTHH:MM:SSZ" -> Unix seconds
fn parse_rfc3339(s : String) -> Int64 raise CelRuntimeError {
  if s.length() < 20 {
    raise InvalidArgument("short timestamp")
  }
  fn d2(str : String, off : Int) -> Int64 {
    let a = str.code_unit_at(off).to_int() - 48
    let b = str.code_unit_at(off + 1).to_int() - 48
    (a * 10 + b).to_int64()
  }
  let yr = d2(s, 0) * 100L + d2(s, 2)
  let mo = d2(s, 5)
  let dy = d2(s, 8)
  let hr = d2(s, 11)
  let mn = d2(s, 14)
  let sc = d2(s, 17)
  // Howard Hinnant civil-from-days formula (UTC)
  let y = if mo <= 2L { yr - 1L } else { yr }
  let era = y / 400L
  let yoe = y - era * 400L
  let m_adj = if mo > 2L { mo - 3L } else { mo + 9L }
  let doy = (153L * m_adj + 2L) / 5L + dy - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  let days = era * 146097L + doe - 719468L
  days * 86400L + hr * 3600L + mn * 60L + sc
}

// Parse IPv4 address "a.b.c.d" -> UInt
fn parse_ipv4(s : String) -> UInt raise CelRuntimeError {
  let mut acc : UInt = 0U
  let mut part : UInt = 0U
  let mut parts = 0
  let mut digits = 0
  for i = 0; i <= s.length(); i = i + 1 {
    let c = if i < s.length() { s.code_unit_at(i).to_int() } else { 46 }
    if c == 46 {
      if digits == 0 || part > 255U || parts >= 4 {
        raise InvalidArgument("invalid IPv4")
      }
      acc = (acc << 8) | part
      part = 0U
      digits = 0
      parts = parts + 1
    } else if is_ascii_digit(c) {
      part = part * 10U + (c - 48).reinterpret_as_uint()
      digits = digits + 1
    } else {
      raise InvalidArgument("invalid IPv4 char")
    }
  }
  if parts != 4 {
    raise InvalidArgument("IPv4 must have 4 octets")
  }
  acc
}

// CIDR containment: cidrContains("10.0.0.0/8", "10.24.1.9")
fn ipv4_cidr_contains(cidr : String, ip_str : String) -> Bool raise CelRuntimeError {
  let mut slash = -1
  for i = 0; i < cidr.length(); i = i + 1 {
    if cidr.code_unit_at(i).to_int() == 47 {
      slash = i
      break
    }
  }
  if slash < 0 {
    raise InvalidArgument("missing /prefix in CIDR")
  }
  let net_str = str_slice(cidr, 0, slash)
  let pfx_str = str_slice(cidr, slash + 1, cidr.length())
  let net = parse_ipv4(net_str)
  let ip = parse_ipv4(ip_str)
  let mut pfx = 0
  for i = 0; i < pfx_str.length(); i = i + 1 {
    let c = pfx_str.code_unit_at(i).to_int()
    if !is_ascii_digit(c) {
      raise InvalidArgument("invalid CIDR prefix")
    }
    pfx = pfx * 10 + (c - 48)
  }
  if pfx < 0 || pfx > 32 {
    raise InvalidArgument("CIDR prefix out of range")
  }
  if pfx == 0 {
    return true
  }
  let shift = 32 - pfx
  let mask = 0xFFFFFFFFU << shift
  (net & mask) == (ip & mask)
}

fn str_slice(s : String, start : Int, end : Int) -> String {
  let lo = if start < 0 { 0 } else if start > s.length() { s.length() } else { start }
  let hi = if end < lo { lo } else if end > s.length() { s.length() } else { end }
  let buf = StringBuilder::new(size_hint=hi - lo)
  for i = lo; i < hi; i = i + 1 {
    buf.write_char(Int::unsafe_to_char(s.code_unit_at(i).to_int()))
  }
  buf.to_string()
}

fn str_starts_with(s : String, pfx : String) -> Bool {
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

fn str_ends_with(s : String, sfx : String) -> Bool {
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

fn str_index_of(s : String, needle : String) -> Int {
  let nlen = needle.length()
  if nlen == 0 {
    return 0
  }
  if nlen > s.length() {
    return -1
  }
  let limit = s.length() - nlen
  for i = 0; i <= limit; i = i + 1 {
    let mut ok = true
    for j = 0; j < nlen; j = j + 1 {
      if s.code_unit_at(i + j) != needle.code_unit_at(j) {
        ok = false
        break
      }
    }
    if ok {
      return i
    }
  }
  -1
}

fn str_lower_ascii(s : String) -> String {
  let buf = StringBuilder::new(size_hint=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c >= 65 && c <= 90 {
      buf.write_char(Int::unsafe_to_char(c + 32))
    } else {
      buf.write_char(Int::unsafe_to_char(c))
    }
  }
  buf.to_string()
}

fn str_upper_ascii(s : String) -> String {
  let buf = StringBuilder::new(size_hint=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c >= 97 && c <= 122 {
      buf.write_char(Int::unsafe_to_char(c - 32))
    } else {
      buf.write_char(Int::unsafe_to_char(c))
    }
  }
  buf.to_string()
}

fn str_trim(s : String) -> String {
  let mut lo = 0
  let mut hi = s.length()
  while lo < hi {
    let c = s.code_unit_at(lo).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      lo = lo + 1
    } else {
      break
    }
  }
  while hi > lo {
    let c = s.code_unit_at(hi - 1).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      hi = hi - 1
    } else {
      break
    }
  }
  str_slice(s, lo, hi)
}

fn str_split(s : String, sep : String) -> Array[String] {
  let out : Array[String] = []
  let slen = sep.length()
  if slen == 0 {
    for i = 0; i < s.length(); i = i + 1 {
      out.push(str_slice(s, i, i + 1))
    }
    return out
  }
  let mut start = 0
  let mut i = 0
  while i + slen <= s.length() {
    let mut matched = true
    for j = 0; j < slen; j = j + 1 {
      if s.code_unit_at(i + j) != sep.code_unit_at(j) {
        matched = false
        break
      }
    }
    if matched {
      out.push(str_slice(s, start, i))
      i = i + slen
      start = i
    } else {
      i = i + 1
    }
  }
  out.push(str_slice(s, start, s.length()))
  out
}

fn str_replace(s : String, old : String, rep : String) -> String {
  if old.length() == 0 {
    return s
  }
  let parts = str_split(s, old)
  let buf = StringBuilder::new(size_hint=s.length())
  for i = 0; i < parts.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(rep)
    }
    buf.write_string(parts[i])
  }
  buf.to_string()
}

// Regex-subset matcher supporting ^, $, ., *, +, ?, [a-z], | alternation
fn regex_match_at(pat : String, pi : Int, txt : String, ti : Int) -> Bool {
  let plen = pat.length()
  let tlen = txt.length()
  if pi >= plen {
    return true
  }
  if pat.code_unit_at(pi).to_int() == 36 && pi + 1 == plen {
    // '$' end anchor
    return ti == tlen
  }
  // Parse single atom at pi -> (atom_end, match_char_fn)
  let mut atom_end = pi + 1
  let c0 = pat.code_unit_at(pi).to_int()
  let mut is_class = false
  let mut class_neg = false
  let mut class_lo = 0
  let mut class_hi = 0
  if c0 == 91 {
    // [...]
    is_class = true
    let mut j = pi + 1
    if j < plen && pat.code_unit_at(j).to_int() == 94 {
      class_neg = true
      j = j + 1
    }
    class_lo = j
    while j < plen && pat.code_unit_at(j).to_int() != 93 {
      j = j + 1
    }
    class_hi = j
    atom_end = if j < plen { j + 1 } else { j }
  } else if c0 == 92 && pi + 1 < plen {
    atom_end = pi + 2
  }

  fn matches_atom(ch : Int) -> Bool {
    if is_class {
      let mut found = false
      let mut k = class_lo
      while k < class_hi {
        let a = pat.code_unit_at(k).to_int()
        if k + 2 < class_hi && pat.code_unit_at(k + 1).to_int() == 45 {
          let b = pat.code_unit_at(k + 2).to_int()
          if ch >= a && ch <= b {
            found = true
          }
          k = k + 3
        } else {
          if ch == a {
            found = true
          }
          k = k + 1
        }
      }
      if class_neg { !found } else { found }
    } else if c0 == 46 {
      true
    } else if c0 == 92 && pi + 1 < plen {
      let esc = pat.code_unit_at(pi + 1).to_int()
      if esc == 100 {
        is_ascii_digit(ch)
      } else if esc == 119 {
        is_ident_part(ch)
      } else {
        ch == esc
      }
    } else {
      ch == c0
    }
  }

  let quant = if atom_end < plen { pat.code_unit_at(atom_end).to_int() } else { 0 }
  if quant == 42 || quant == 43 || quant == 63 {
    let next_pi = atom_end + 1
    let min_reps = if quant == 43 { 1 } else { 0 }
    let max_reps = if quant == 63 { 1 } else { tlen - ti }
    let mut reps = 0
    while reps < max_reps && ti + reps < tlen && matches_atom(txt.code_unit_at(ti + reps).to_int()) {
      reps = reps + 1
    }
    let mut r = reps
    while r >= min_reps {
      if regex_match_at(pat, next_pi, txt, ti + r) {
        return true
      }
      r = r - 1
    }
    false
  } else {
    if ti < tlen && matches_atom(txt.code_unit_at(ti).to_int()) {
      regex_match_at(pat, atom_end, txt, ti + 1)
    } else {
      false
    }
  }
}

fn cel_regex_matches(txt : String, pat : String) -> Bool {
  // Handle top-level '|' alternation
  let alts = str_split(pat, "|")
  for a = 0; a < alts.length(); a = a + 1 {
    let p = alts[a]
    if p.length() > 0 && p.code_unit_at(0).to_int() == 94 {
      if regex_match_at(p, 1, txt, 0) {
        return true
      }
    } else {
      for ti = 0; ti <= txt.length(); ti = ti + 1 {
        if regex_match_at(p, 0, txt, ti) {
          return true
        }
      }
    }
  }
  false
}

// Semver comparison: "v1.24.3" vs "1.22.0" -> -1, 0, 1
fn semver_compare(a : String, b : String) -> Int64 {
  fn parse_parts(s : String) -> (Int, Int, Int) {
    let clean = if s.length() > 0 && (s.code_unit_at(0).to_int() == 118 || s.code_unit_at(0).to_int() == 86) {
      str_slice(s, 1, s.length())
    } else {
      s
    }
    let segs = str_split(clean, ".")
    fn to_num(seg : String) -> Int {
      let mut n = 0
      for i = 0; i < seg.length(); i = i + 1 {
        let c = seg.code_unit_at(i).to_int()
        if is_ascii_digit(c) {
          n = n * 10 + (c - 48)
        } else {
          break
        }
      }
      n
    }
    let maj = if segs.length() > 0 { to_num(segs[0]) } else { 0 }
    let min = if segs.length() > 1 { to_num(segs[1]) } else { 0 }
    let pat = if segs.length() > 2 { to_num(segs[2]) } else { 0 }
    (maj, min, pat)
  }
  let (a1, a2, a3) = parse_parts(a)
  let (b1, b2, b3) = parse_parts(b)
  if a1 != b1 {
    if a1 < b1 { -1L } else { 1L }
  } else if a2 != b2 {
    if a2 < b2 { -1L } else { 1L }
  } else if a3 != b3 {
    if a3 < b3 { -1L } else { 1L }
  } else {
    0L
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

fn hash_cel_val(h_in : UInt64, v : CelVal) -> UInt64 {
  match v {
    VSmall(TagNull) => mix64(h_in, 0x101UL)
    VSmall(TagFalse) => mix64(h_in, 0x102UL)
    VSmall(TagTrue) => mix64(h_in, 0x103UL)
    VInt(n) => mix64(mix64(h_in, 0x201UL), n.reinterpret_as_uint64())
    VUint(u) => mix64(mix64(h_in, 0x202UL), u)
    VDouble(d) => mix64(mix64(h_in, 0x203UL), d.reinterpret_as_uint64())
    VString(s) => hash_str(mix64(h_in, 0x204UL), s)
    VBytes(bs) => {
      let mut h = mix64(h_in, 0x205UL)
      h = mix64(h, bs.length().to_uint64())
      for i = 0; i < bs.length(); i = i + 1 {
        h = mix64(h, bs[i].to_uint64())
      }
      h
    }
    VTimestamp(ts) => mix64(mix64(h_in, 0x206UL), ts.reinterpret_as_uint64())
    VDuration(dur) => mix64(mix64(h_in, 0x207UL), dur.reinterpret_as_uint64())
    VList(xs) => {
      let mut h = mix64(mix64(h_in, 0x301UL), xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        h = hash_cel_val(h, xs[i])
      }
      h
    }
    VMap(m) => {
      let keys : Array[String] = []
      m.each(fn(k, _val) { keys.push(k) })
      keys.sort()
      let mut h = mix64(mix64(h_in, 0x302UL), keys.length().to_uint64())
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        h = hash_str(h, k)
        match m.get(k) {
          Some(val) => h = hash_cel_val(h, val)
          None => ()
        }
      }
      h
    }
    VMessage(name, m) => {
      let h0 = hash_str(mix64(h_in, 0x303UL), name)
      hash_cel_val(h0, VMap(m))
    }
  }
}
