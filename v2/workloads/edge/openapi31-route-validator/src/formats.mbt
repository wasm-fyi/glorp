pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

pub fn fnv1a_str(h : UInt64, s : String) -> UInt64 {
  let mut x = h
  let n = s.length()
  for i = 0; i < n; i = i + 1 {
    let cu = s.code_unit_at(i).to_int().to_uint64()
    x = (x ^ (cu & 0xFFUL)) * 1099511628211UL
  }
  x = (x ^ n.to_uint64()) * 1099511628211UL
  x
}

pub fn ascii_lower(s : String) -> String {
  let n = s.length()
  let buf = StringBuilder::new(size_hint=n)
  for i = 0; i < n; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c >= 65 && c <= 90 {
      buf.write_char((c + 32).unsafe_to_char())
    } else {
      buf.write_char(c.unsafe_to_char())
    }
  }
  buf.to_string()
}

pub fn str_slice(s : String, start : Int, end_ : Int) -> String {
  let n = s.length()
  let a = if start < 0 { 0 } else if start > n { n } else { start }
  let b = if end_ < a { a } else if end_ > n { n } else { end_ }
  let buf = StringBuilder::new(size_hint=b - a)
  for i = a; i < b; i = i + 1 {
    buf.write_char(s.code_unit_at(i).to_int().unsafe_to_char())
  }
  buf.to_string()
}

pub fn str_trim_ascii(s : String) -> String {
  let n = s.length()
  let mut a = 0
  let mut b = n
  while a < b {
    let c = s.code_unit_at(a).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      a = a + 1
    } else {
      break
    }
  }
  while b > a {
    let c = s.code_unit_at(b - 1).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      b = b - 1
    } else {
      break
    }
  }
  str_slice(s, a, b)
}

pub fn split_char(s : String, sep : Int) -> Array[String] {
  let out : Array[String] = []
  let n = s.length()
  let mut start = 0
  for i = 0; i < n; i = i + 1 {
    if s.code_unit_at(i).to_int() == sep {
      out.push(str_slice(s, start, i))
      start = i + 1
    }
  }
  out.push(str_slice(s, start, n))
  out
}

pub fn index_of_char(s : String, target : Int) -> Int {
  let n = s.length()
  for i = 0; i < n; i = i + 1 {
    if s.code_unit_at(i).to_int() == target {
      return i
    }
  }
  -1
}

pub fn last_index_of_char(s : String, target : Int) -> Int {
  let mut i = s.length() - 1
  while i >= 0 {
    if s.code_unit_at(i).to_int() == target {
      return i
    }
    i = i - 1
  }
  -1
}

pub fn starts_with_str(s : String, prefix : String) -> Bool {
  let pn = prefix.length()
  if s.length() < pn {
    return false
  }
  for i = 0; i < pn; i = i + 1 {
    if s.code_unit_at(i) != prefix.code_unit_at(i) {
      return false
    }
  }
  true
}

fn hex_val(c : Int) -> Int {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 87
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    -1
  }
}

pub fn percent_decode(s : String) -> String {
  let n = s.length()
  let buf = StringBuilder::new(size_hint=n)
  let mut i = 0
  while i < n {
    let c = s.code_unit_at(i).to_int()
    if c == 37 && i + 2 < n {
      let h1 = hex_val(s.code_unit_at(i + 1).to_int())
      let h2 = hex_val(s.code_unit_at(i + 2).to_int())
      if h1 >= 0 && h2 >= 0 {
        buf.write_char(((h1 << 4) | h2).unsafe_to_char())
        i = i + 3
        continue
      }
    } else if c == 43 {
      buf.write_char(' ')
      i = i + 1
      continue
    }
    buf.write_char(c.unsafe_to_char())
    i = i + 1
  }
  buf.to_string()
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_alpha(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
}

fn is_alnum(c : Int) -> Bool {
  is_alpha(c) || is_digit(c)
}

fn parse_ndigits(s : String, off : Int, count : Int) -> Int {
  let mut v = 0
  for i = 0; i < count; i = i + 1 {
    let c = s.code_unit_at(off + i).to_int()
    if !is_digit(c) {
      return -1
    }
    v = v * 10 + (c - 48)
  }
  v
}

fn is_leap(y : Int) -> Bool {
  (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

fn days_in_month(y : Int, m : Int) -> Int {
  match m {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap(y) { 29 } else { 28 }
    _ => 0
  }
}

pub fn validate_uuid(s : String) -> Bool {
  if s.length() != 36 {
    return false
  }
  for i = 0; i < 36; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if i == 8 || i == 13 || i == 18 || i == 23 {
      if c != 45 {
        return false
      }
    } else if hex_val(c) < 0 {
      return false
    }
  }
  true
}

pub fn validate_date(s : String) -> Bool {
  if s.length() != 10 {
    return false
  }
  if s.code_unit_at(4).to_int() != 45 || s.code_unit_at(7).to_int() != 45 {
    return false
  }
  let y = parse_ndigits(s, 0, 4)
  let m = parse_ndigits(s, 5, 2)
  let d = parse_ndigits(s, 8, 2)
  if y < 0 || m < 1 || m > 12 {
    return false
  }
  d >= 1 && d <= days_in_month(y, m)
}

pub fn validate_datetime(s : String) -> Bool {
  let n = s.length()
  if n < 20 {
    return false
  }
  if !validate_date(str_slice(s, 0, 10)) {
    return false
  }
  let sep = s.code_unit_at(10).to_int()
  if sep != 84 && sep != 116 && sep != 32 {
    return false
  }
  if s.code_unit_at(13).to_int() != 58 || s.code_unit_at(16).to_int() != 58 {
    return false
  }
  let hh = parse_ndigits(s, 11, 2)
  let mm = parse_ndigits(s, 14, 2)
  let ss = parse_ndigits(s, 17, 2)
  if hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 {
    return false
  }
  let mut pos = 19
  if pos < n && s.code_unit_at(pos).to_int() == 46 {
    pos = pos + 1
    let start = pos
    while pos < n && is_digit(s.code_unit_at(pos).to_int()) {
      pos = pos + 1
    }
    if pos == start {
      return false
    }
  }
  if pos >= n {
    return false
  }
  let tz = s.code_unit_at(pos).to_int()
  if tz == 90 || tz == 122 {
    return pos + 1 == n
  }
  if tz == 43 || tz == 45 {
    if pos + 6 != n || s.code_unit_at(pos + 3).to_int() != 58 {
      return false
    }
    let th = parse_ndigits(s, pos + 1, 2)
    let tm = parse_ndigits(s, pos + 4, 2)
    return th >= 0 && th <= 23 && tm >= 0 && tm <= 59
  }
  false
}

pub fn validate_hostname(s : String) -> Bool {
  let n = s.length()
  if n == 0 || n > 253 {
    return false
  }
  let mut label_len = 0
  for i = 0; i < n; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 46 {
      if label_len == 0 || label_len > 63 || s.code_unit_at(i - 1).to_int() == 45 {
        return false
      }
      label_len = 0
    } else {
      if label_len == 0 && c == 45 {
        return false
      }
      if !is_alnum(c) && c != 45 {
        return false
      }
      label_len = label_len + 1
      if label_len > 63 {
        return false
      }
    }
  }
  label_len > 0 && s.code_unit_at(n - 1).to_int() != 45
}

pub fn validate_email(s : String) -> Bool {
  let n = s.length()
  if n < 3 || n > 254 {
    return false
  }
  let at = index_of_char(s, 64)
  if at <= 0 || at >= n - 1 || at > 64 {
    return false
  }
  if s.code_unit_at(0).to_int() == 46 || s.code_unit_at(at - 1).to_int() == 46 {
    return false
  }
  for i = 0; i < at; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 64 {
      return false
    }
    if c == 46 && i + 1 < at && s.code_unit_at(i + 1).to_int() == 46 {
      return false
    }
    if !is_alnum(c) && c != 46 && c != 95 && c != 45 && c != 43 {
      return false
    }
  }
  let domain = str_slice(s, at + 1, n)
  index_of_char(domain, 46) > 0 && validate_hostname(domain)
}

pub fn validate_ipv4(s : String) -> Bool {
  let parts = split_char(s, 46)
  if parts.length() != 4 {
    return false
  }
  for i = 0; i < 4; i = i + 1 {
    let p = parts[i]
    let plen = p.length()
    if plen == 0 || plen > 3 {
      return false
    }
    if plen > 1 && p.code_unit_at(0).to_int() == 48 {
      return false
    }
    let v = parse_ndigits(p, 0, plen)
    if v < 0 || v > 255 {
      return false
    }
  }
  true
}

pub fn validate_uri(s : String) -> Bool {
  let n = s.length()
  if n < 4 {
    return false
  }
  let colon = index_of_char(s, 58)
  if colon <= 0 {
    return false
  }
  if !is_alpha(s.code_unit_at(0).to_int()) {
    return false
  }
  for i = 1; i < colon; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if !is_alnum(c) && c != 43 && c != 45 && c != 46 {
      return false
    }
  }
  for i = colon + 1; i < n; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c <= 32 || c >= 127 {
      return false
    }
  }
  true
}

pub fn validate_format(fmt : SchemaFormat, s : String) -> Bool {
  match fmt {
    FmtNone => true
    FmtUuid => validate_uuid(s)
    FmtEmail => validate_email(s)
    FmtDateTime => validate_datetime(s)
    FmtDate => validate_date(s)
    FmtIpv4 => validate_ipv4(s)
    FmtUri => validate_uri(s)
    FmtHostname => validate_hostname(s)
  }
}
