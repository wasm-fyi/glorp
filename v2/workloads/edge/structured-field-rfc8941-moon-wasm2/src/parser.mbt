// Strict RFC 8941 §4.2 Structured Field Values Parser

priv struct SfParser {
  src : String
  len : Int
  mut pos : Int
}

fn SfParser::new(src : String) -> SfParser {
  { src, len: src.length(), pos: 0 }
}

fn SfParser::peek(self : SfParser) -> Int {
  if self.pos < self.len {
    self.src.code_unit_at(self.pos).to_int()
  } else {
    -1
  }
}

fn SfParser::peek_at(self : SfParser, off : Int) -> Int {
  let idx = self.pos + off
  if idx >= 0 && idx < self.len {
    self.src.code_unit_at(idx).to_int()
  } else {
    -1
  }
}

fn SfParser::skip_sp(self : SfParser) -> Unit {
  while self.pos < self.len && self.peek() == 0x20 {
    self.pos = self.pos + 1
  }
}

fn SfParser::skip_ows(self : SfParser) -> Unit {
  while self.pos < self.len {
    let c = self.peek()
    if c == 0x20 || c == 0x09 {
      self.pos = self.pos + 1
    } else {
      break
    }
  }
}

fn is_digit(c : Int) -> Bool {
  c >= 0x30 && c <= 0x39
}

fn is_lcalpha(c : Int) -> Bool {
  c >= 0x61 && c <= 0x7a
}

fn is_alpha(c : Int) -> Bool {
  (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a)
}

fn is_tchar(c : Int) -> Bool {
  is_alpha(c) ||
  is_digit(c) ||
  c == 0x21 ||
  c == 0x23 ||
  c == 0x24 ||
  c == 0x25 ||
  c == 0x26 ||
  c == 0x27 ||
  c == 0x2a ||
  c == 0x2b ||
  c == 0x2d ||
  c == 0x2e ||
  c == 0x5e ||
  c == 0x5f ||
  c == 0x60 ||
  c == 0x7c ||
  c == 0x7e
}

fn is_key_char(c : Int) -> Bool {
  is_lcalpha(c) ||
  is_digit(c) ||
  c == 0x5f ||
  c == 0x2d ||
  c == 0x2e ||
  c == 0x2a
}

fn SfParser::slice_ascii(self : SfParser, start : Int, end : Int) -> String {
  let sb = StringBuilder::new()
  let mut i = start
  while i < end {
    sb.write_char(self.src.code_unit_at(i).to_int().unsafe_to_char())
    i = i + 1
  }
  sb.to_string()
}

fn SfParser::parse_key(self : SfParser) -> String raise SfError {
  let start = self.pos
  let first = self.peek()
  if !(is_lcalpha(first) || first == 0x2a) {
    raise InvalidKey(self.pos)
  }
  self.pos = self.pos + 1
  while self.pos < self.len && is_key_char(self.peek()) {
    self.pos = self.pos + 1
  }
  self.slice_ascii(start, self.pos)
}

fn SfParser::parse_number(self : SfParser) -> SfBareItem raise SfError {
  let mut sign : Int64 = 1L
  if self.peek() == 0x2d {
    sign = -1L
    self.pos = self.pos + 1
  }
  if !is_digit(self.peek()) {
    raise UnexpectedChar(self.pos, self.peek())
  }
  let mut is_dec = false
  let mut int_digits = 0
  let mut frac_digits = 0
  let mut int_val : Int64 = 0L
  let mut frac_val : Int64 = 0L

  while self.pos < self.len {
    let c = self.peek()
    if is_digit(c) {
      let d = (c - 0x30).to_int64()
      if !is_dec {
        int_digits = int_digits + 1
        if int_digits > 15 {
          raise RangeOverflow(self.pos)
        }
        int_val = int_val * 10L + d
      } else {
        frac_digits = frac_digits + 1
        if frac_digits > 3 {
          raise InvalidDecimal(self.pos)
        }
        frac_val = frac_val * 10L + d
      }
      self.pos = self.pos + 1
    } else if c == 0x2e && !is_dec {
      if int_digits > 12 {
        raise InvalidDecimal(self.pos)
      }
      is_dec = true
      self.pos = self.pos + 1
      if !is_digit(self.peek()) {
        raise InvalidDecimal(self.pos)
      }
    } else {
      break
    }
  }

  if is_dec {
    if frac_digits == 1 {
      frac_val = frac_val * 100L
    } else if frac_digits == 2 {
      frac_val = frac_val * 10L
    }
    let scaled = sign * (int_val * 1000L + frac_val)
    SfDec(scaled)
  } else {
    SfInt(sign * int_val)
  }
}

fn SfParser::parse_string(self : SfParser) -> SfBareItem raise SfError {
  self.pos = self.pos + 1 // consume opening '"'
  let sb = StringBuilder::new()
  while self.pos < self.len {
    let c = self.peek()
    self.pos = self.pos + 1
    if c == 0x5c { // '\\'
      if self.pos >= self.len {
        raise InvalidString(self.pos)
      }
      let esc = self.peek()
      self.pos = self.pos + 1
      if esc != 0x22 && esc != 0x5c {
        raise InvalidString(self.pos)
      }
      sb.write_char(esc.unsafe_to_char())
    } else if c == 0x22 { // '"'
      return SfStr(sb.to_string())
    } else if c < 0x20 || c > 0x7e {
      raise InvalidString(self.pos)
    } else {
      sb.write_char(c.unsafe_to_char())
    }
  }
  raise InvalidString(self.pos)
}

fn SfParser::parse_token(self : SfParser) -> SfBareItem raise SfError {
  let start = self.pos
  let c0 = self.peek()
  if !(is_alpha(c0) || c0 == 0x2a) {
    raise UnexpectedChar(self.pos, c0)
  }
  self.pos = self.pos + 1
  while self.pos < self.len {
    let c = self.peek()
    if is_tchar(c) || c == 0x3a || c == 0x2f {
      self.pos = self.pos + 1
    } else {
      break
    }
  }
  SfTok(self.slice_ascii(start, self.pos))
}

fn b64_val(c : Int) -> Int {
  if c >= 0x41 && c <= 0x5a {
    c - 0x41
  } else if c >= 0x61 && c <= 0x7a {
    c - 0x61 + 26
  } else if c >= 0x30 && c <= 0x39 {
    c - 0x30 + 52
  } else if c == 0x2b {
    62
  } else if c == 0x2f {
    63
  } else {
    -1
  }
}

fn SfParser::parse_byte_seq(self : SfParser) -> SfBareItem raise SfError {
  self.pos = self.pos + 1 // consume ':'
  let start = self.pos
  while self.pos < self.len && self.peek() != 0x3a {
    self.pos = self.pos + 1
  }
  if self.pos >= self.len {
    raise InvalidBase64(self.pos)
  }
  let end = self.pos
  self.pos = self.pos + 1 // consume closing ':'
  let b64_len = end - start
  if b64_len % 4 != 0 {
    raise InvalidBase64(start)
  }
  let out : Array[Byte] = []
  let mut i = start
  while i < end {
    let c0 = self.src.code_unit_at(i).to_int()
    let c1 = self.src.code_unit_at(i + 1).to_int()
    let c2 = self.src.code_unit_at(i + 2).to_int()
    let c3 = self.src.code_unit_at(i + 3).to_int()
    let v0 = b64_val(c0)
    let v1 = b64_val(c1)
    if v0 < 0 || v1 < 0 {
      raise InvalidBase64(i)
    }
    if c2 == 0x3d {
      if c3 != 0x3d || i + 4 != end {
        raise InvalidBase64(i + 2)
      }
      if (v1 & 0x0f) != 0 {
        raise InvalidBase64(i + 1)
      }
      out.push(((v0 << 2) | (v1 >> 4)).to_byte())
    } else {
      let v2 = b64_val(c2)
      if v2 < 0 {
        raise InvalidBase64(i + 2)
      }
      if c3 == 0x3d {
        if i + 4 != end || (v2 & 0x03) != 0 {
          raise InvalidBase64(i + 3)
        }
        out.push(((v0 << 2) | (v1 >> 4)).to_byte())
        out.push((((v1 & 0x0f) << 4) | (v2 >> 2)).to_byte())
      } else {
        let v3 = b64_val(c3)
        if v3 < 0 {
          raise InvalidBase64(i + 3)
        }
        out.push(((v0 << 2) | (v1 >> 4)).to_byte())
        out.push((((v1 & 0x0f) << 4) | (v2 >> 2)).to_byte())
        out.push((((v2 & 0x03) << 6) | v3).to_byte())
      }
    }
    i = i + 4
  }
  SfBytes(out)
}

fn SfParser::parse_boolean(self : SfParser) -> SfBareItem raise SfError {
  self.pos = self.pos + 1 // consume '?'
  let c = self.peek()
  if c == 0x31 {
    self.pos = self.pos + 1
    SfBool(true)
  } else if c == 0x30 {
    self.pos = self.pos + 1
    SfBool(false)
  } else {
    raise UnexpectedChar(self.pos, c)
  }
}

fn SfParser::parse_bare_item(self : SfParser) -> SfBareItem raise SfError {
  let c = self.peek()
  if c == 0x2d || is_digit(c) {
    self.parse_number()
  } else if c == 0x22 {
    self.parse_string()
  } else if is_alpha(c) || c == 0x2a {
    self.parse_token()
  } else if c == 0x3a {
    self.parse_byte_seq()
  } else if c == 0x3f {
    self.parse_boolean()
  } else {
    raise UnexpectedChar(self.pos, c)
  }
}

fn upsert_param(params : Array[SfParam], key : String, val : SfBareItem) -> Unit {
  let mut i = 0
  while i < params.length() {
    if params[i].key == key {
      params[i] = { key, val }
      return
    }
    i = i + 1
  }
  params.push({ key, val })
}

fn SfParser::parse_params(self : SfParser) -> Array[SfParam] raise SfError {
  let params : Array[SfParam] = []
  while self.peek() == 0x3b { // ';'
    self.pos = self.pos + 1
    self.skip_sp()
    let k = self.parse_key()
    let mut v : SfBareItem = SfBool(true)
    if self.peek() == 0x3d { // '='
      self.pos = self.pos + 1
      v = self.parse_bare_item()
    }
    upsert_param(params, k, v)
  }
  params
}

fn SfParser::parse_item(self : SfParser) -> SfItem raise SfError {
  let bare = self.parse_bare_item()
  let params = self.parse_params()
  { bare, params }
}

fn SfParser::parse_inner_list(self : SfParser) -> SfInnerList raise SfError {
  self.pos = self.pos + 1 // consume '('
  let items : Array[SfItem] = []
  while self.pos < self.len {
    self.skip_sp()
    if self.peek() == 0x29 { // ')'
      self.pos = self.pos + 1
      let params = self.parse_params()
      return { items, params }
    }
    items.push(self.parse_item())
    let next = self.peek()
    if next != 0x20 && next != 0x29 {
      raise UnexpectedChar(self.pos, next)
    }
  }
  raise UnexpectedChar(self.pos, -1)
}

fn SfParser::parse_item_or_inner_list(self : SfParser) -> SfMember raise SfError {
  if self.peek() == 0x28 {
    MemberInnerList(self.parse_inner_list())
  } else {
    MemberItem(self.parse_item())
  }
}

fn parse_sf_item(src : String) -> SfField raise SfError {
  let p = SfParser::new(src)
  p.skip_sp()
  if p.pos >= p.len {
    raise EmptyInput
  }
  let item = p.parse_item()
  p.skip_sp()
  if p.pos < p.len {
    raise TrailingData(p.pos)
  }
  FieldItem(item)
}

fn parse_sf_list(src : String) -> SfField raise SfError {
  let p = SfParser::new(src)
  p.skip_sp()
  let members : Array[SfMember] = []
  while p.pos < p.len {
    members.push(p.parse_item_or_inner_list())
    p.skip_ows()
    if p.pos >= p.len {
      break
    }
    if p.peek() != 0x2c { // ','
      raise UnexpectedChar(p.pos, p.peek())
    }
    p.pos = p.pos + 1
    p.skip_ows()
    if p.pos >= p.len {
      raise UnexpectedChar(p.pos, -1)
    }
  }
  FieldList(members)
}

fn upsert_dict(entries : Array[SfDictEntry], key : String, member : SfMember) -> Unit {
  let mut i = 0
  while i < entries.length() {
    if entries[i].key == key {
      entries[i] = { key, member }
      return
    }
    i = i + 1
  }
  entries.push({ key, member })
}

fn parse_sf_dict(src : String) -> SfField raise SfError {
  let p = SfParser::new(src)
  p.skip_sp()
  let entries : Array[SfDictEntry] = []
  while p.pos < p.len {
    let k = p.parse_key()
    let mem : SfMember = if p.peek() == 0x3d {
      p.pos = p.pos + 1
      p.parse_item_or_inner_list()
    } else {
      let params = p.parse_params()
      MemberItem({ bare: SfBool(true), params })
    }
    upsert_dict(entries, k, mem)
    p.skip_ows()
    if p.pos >= p.len {
      break
    }
    if p.peek() != 0x2c {
      raise UnexpectedChar(p.pos, p.peek())
    }
    p.pos = p.pos + 1
    p.skip_ows()
    if p.pos >= p.len {
      raise UnexpectedChar(p.pos, -1)
    }
  }
  FieldDict(entries)
}
