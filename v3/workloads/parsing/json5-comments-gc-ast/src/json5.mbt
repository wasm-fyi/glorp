///|
pub enum Json5Value {
  J5Null
  J5Bool(Bool)
  J5Int(Int64)
  J5Float(Double)
  J5PosInf
  J5NegInf
  J5NaN
  J5Str(String)
  J5Arr(Array[Json5Value])
  J5Obj(Array[(String, Json5Value)])
}

///|
pub suberror Json5Error {
  InvalidIdentifier(Int, Int)
  UnterminatedComment(Int, Int)
  UnterminatedString(Int, Int)
  InvalidNumber(Int, Int)
  UnexpectedToken(Int, Int)
  TrailingGarbage(Int, Int)
  MaxDepthExceeded(Int, Int)
}

///|
priv struct Json5Parser {
  src : String
  len : Int
  mut pos : Int
  mut line : Int
  mut col : Int
  mut comment_count : Int
  mut trailing_commas : Int
  mut unquoted_keys : Int
  mut hex_numbers : Int
}

///|
fn Json5Parser::peek(self : Json5Parser) -> Int {
  if self.pos < self.len {
    self.src[self.pos].to_int()
  } else {
    -1
  }
}

///|
fn Json5Parser::peek_at(self : Json5Parser, off : Int) -> Int {
  let idx = self.pos + off
  if idx < self.len {
    self.src[idx].to_int()
  } else {
    -1
  }
}

///|
fn Json5Parser::bump(self : Json5Parser) -> Int {
  if self.pos >= self.len {
    return -1
  }
  let c = self.src[self.pos].to_int()
  self.pos += 1
  if c == '\n' {
    self.line += 1
    self.col = 1
  } else {
    self.col += 1
  }
  c
}

///|
fn is_ws(c : Int) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0x0B || c == 0x0C || c == 0xA0 || c == 0xFEFF
}

///|
fn is_id_start(c : Int) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$' || c >= 0x80
}

///|
fn is_digit(c : Int) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_id_part(c : Int) -> Bool {
  is_id_start(c) || is_digit(c)
}

///|
fn hex_val(c : Int) -> Int {
  if c >= '0' && c <= '9' {
    c - '0'
  } else if c >= 'a' && c <= 'f' {
    10 + (c - 'a')
  } else if c >= 'A' && c <= 'F' {
    10 + (c - 'A')
  } else {
    -1
  }
}

///|
fn Json5Parser::skip_ws_and_comments(self : Json5Parser) -> Unit raise Json5Error {
  while self.pos < self.len {
    let c = self.peek()
    if is_ws(c) {
      let _ = self.bump()
      continue
    }
    if c == '/' && self.peek_at(1) == '/' {
      self.comment_count += 1
      let _ = self.bump()
      let _ = self.bump()
      while self.pos < self.len {
        let ch = self.bump()
        if ch == '\n' || ch == '\r' || ch == 0x2028 || ch == 0x2029 {
          break
        }
      }
      continue
    }
    if c == '/' && self.peek_at(1) == '*' {
      self.comment_count += 1
      let s_line = self.line
      let s_col = self.col
      let _ = self.bump()
      let _ = self.bump()
      let mut closed = false
      while self.pos < self.len {
        let ch = self.bump()
        if ch == '*' && self.peek() == '/' {
          let _ = self.bump()
          closed = true
          break
        }
      }
      if !closed {
        raise UnterminatedComment(s_line, s_col)
      }
      continue
    }
    break
  }
}

///|
fn Json5Parser::read_hex_n(self : Json5Parser, n : Int) -> Int raise Json5Error {
  let mut acc = 0
  for _i = 0; _i < n; _i = _i + 1 {
    let c = self.bump()
    let hv = hex_val(c)
    if hv < 0 {
      raise UnexpectedToken(self.line, self.col)
    }
    acc = (acc << 4) | hv
  }
  acc
}

///|
fn Json5Parser::parse_string(self : Json5Parser) -> String raise Json5Error {
  let s_line = self.line
  let s_col = self.col
  let quote = self.bump()
  let sb = StringBuilder()
  while self.pos < self.len {
    let c = self.bump()
    if c == quote {
      return sb.to_string()
    }
    if c == '\n' || c == '\r' {
      raise UnterminatedString(s_line, s_col)
    }
    if c == '\\' {
      if self.pos >= self.len {
        raise UnterminatedString(s_line, s_col)
      }
      let esc = self.bump()
      match esc {
        '\n' => ()
        '\r' => if self.peek() == '\n' { let _ = self.bump() }
        'b' => sb.write_char('\b')
        'f' => sb.write_char(Int::unsafe_to_char(12))
        'n' => sb.write_char('\n')
        'r' => sb.write_char('\r')
        't' => sb.write_char('\t')
        'v' => sb.write_char(Int::unsafe_to_char(11))
        '0' => sb.write_char(Int::unsafe_to_char(0))
        'x' => sb.write_char(Int::unsafe_to_char(self.read_hex_n(2)))
        'u' => sb.write_char(Int::unsafe_to_char(self.read_hex_n(4)))
        _ => sb.write_char(Int::unsafe_to_char(esc))
      }
    } else {
      sb.write_char(Int::unsafe_to_char(c))
    }
  }
  raise UnterminatedString(s_line, s_col)
}

///|
fn Json5Parser::match_lit(self : Json5Parser, word : String) -> Bool {
  let wlen = word.length()
  if self.pos + wlen > self.len {
    return false
  }
  for i = 0; i < wlen; i = i + 1 {
    if self.src[self.pos + i] != word[i] {
      return false
    }
  }
  let after = self.peek_at(wlen)
  if is_id_part(after) {
    return false
  }
  for _i = 0; _i < wlen; _i = _i + 1 {
    let _ = self.bump()
  }
  true
}

///|
fn Json5Parser::parse_identifier(self : Json5Parser) -> String raise Json5Error {
  let s_line = self.line
  let s_col = self.col
  let sb = StringBuilder()
  let first = self.peek()
  if first == '\\' && self.peek_at(1) == 'u' {
    let _ = self.bump()
    let _ = self.bump()
    let cp = self.read_hex_n(4)
    if !is_id_start(cp) {
      raise InvalidIdentifier(s_line, s_col)
    }
    sb.write_char(Int::unsafe_to_char(cp))
  } else if is_id_start(first) {
    sb.write_char(Int::unsafe_to_char(self.bump()))
  } else {
    raise InvalidIdentifier(s_line, s_col)
  }

  while self.pos < self.len {
    let c = self.peek()
    if c == '\\' && self.peek_at(1) == 'u' {
      let _ = self.bump()
      let _ = self.bump()
      let cp = self.read_hex_n(4)
      if !is_id_part(cp) {
        raise InvalidIdentifier(s_line, s_col)
      }
      sb.write_char(Int::unsafe_to_char(cp))
    } else if is_id_part(c) {
      sb.write_char(Int::unsafe_to_char(self.bump()))
    } else {
      break
    }
  }
  sb.to_string()
}

///|
fn Json5Parser::parse_number(self : Json5Parser) -> Json5Value raise Json5Error {
  let n_line = self.line
  let n_col = self.col
  let mut sign = 1
  let first = self.peek()
  if first == '+' {
    let _ = self.bump()
  } else if first == '-' {
    sign = -1
    let _ = self.bump()
  }

  if self.match_lit("Infinity") {
    return if sign < 0 { J5NegInf } else { J5PosInf }
  }
  if self.match_lit("NaN") {
    return J5NaN
  }

  // Hex integer `0x...` or `0X...`
  if self.peek() == '0' && (self.peek_at(1) == 'x' || self.peek_at(1) == 'X') {
    let _ = self.bump()
    let _ = self.bump()
    let mut digits = 0
    let mut val = 0L
    while self.pos < self.len {
      let hv = hex_val(self.peek())
      if hv < 0 {
        break
      }
      val = (val << 4) | hv.to_int64()
      digits += 1
      let _ = self.bump()
    }
    if digits == 0 || is_id_start(self.peek()) {
      raise InvalidNumber(n_line, n_col)
    }
    self.hex_numbers += 1
    return J5Int(if sign < 0 { -val } else { val })
  }

  let mut int_part = 0L
  let mut has_int = false
  let mut has_frac = false
  let mut frac_num = 0.0
  let mut frac_div = 1.0

  while is_digit(self.peek()) {
    has_int = true
    int_part = int_part * 10L + (self.bump() - '0').to_int64()
  }

  if self.peek() == '.' {
    has_frac = true
    let _ = self.bump()
    while is_digit(self.peek()) {
      frac_num = frac_num * 10.0 + (self.bump() - '0').to_double()
      frac_div = frac_div * 10.0
    }
  }

  if !has_int && !has_frac {
    raise InvalidNumber(n_line, n_col)
  }

  let mut has_exp = false
  let mut exp_sign = 1
  let mut exp_val = 0
  if self.peek() == 'e' || self.peek() == 'E' {
    has_exp = true
    let _ = self.bump()
    if self.peek() == '+' {
      let _ = self.bump()
    } else if self.peek() == '-' {
      exp_sign = -1
      let _ = self.bump()
    }
    let mut edig = 0
    while is_digit(self.peek()) {
      exp_val = exp_val * 10 + (self.bump() - '0')
      edig += 1
    }
    if edig == 0 {
      raise InvalidNumber(n_line, n_col)
    }
  }

  if is_id_start(self.peek()) {
    raise InvalidNumber(n_line, n_col)
  }

  if !has_frac && !has_exp {
    return J5Int(if sign < 0 { -int_part } else { int_part })
  }

  let mut f = int_part.to_double() + frac_num / frac_div
  if has_exp {
    let mut mult = 1.0
    for _i = 0; _i < exp_val; _i = _i + 1 {
      mult = mult * 10.0
    }
    f = if exp_sign < 0 { f / mult } else { f * mult }
  }
  J5Float(if sign < 0 { -f } else { f })
}

///|
fn Json5Parser::parse_value(self : Json5Parser, depth : Int) -> Json5Value raise Json5Error {
  if depth > 64 {
    raise MaxDepthExceeded(self.line, self.col)
  }
  self.skip_ws_and_comments()
  let c = self.peek()
  if c < 0 {
    raise UnexpectedToken(self.line, self.col)
  }
  if c == '{' {
    let _ = self.bump()
    let entries : Array[(String, Json5Value)] = []
    self.skip_ws_and_comments()
    if self.peek() == '}' {
      let _ = self.bump()
      return J5Obj(entries)
    }
    while true {
      self.skip_ws_and_comments()
      if self.peek() == '}' {
        self.trailing_commas += 1
        let _ = self.bump()
        break
      }
      let key = match self.peek() {
        '"' | '\'' => self.parse_string()
        _ => {
          self.unquoted_keys += 1
          self.parse_identifier()
        }
      }
      self.skip_ws_and_comments()
      if self.peek() != ':' {
        raise UnexpectedToken(self.line, self.col)
      }
      let _ = self.bump()
      let val = self.parse_value(depth + 1)
      entries.push((key, val))
      self.skip_ws_and_comments()
      if self.peek() == ',' {
        let _ = self.bump()
      } else if self.peek() == '}' {
        let _ = self.bump()
        break
      } else {
        raise UnexpectedToken(self.line, self.col)
      }
    }
    return J5Obj(entries)
  }
  if c == '[' {
    let _ = self.bump()
    let elems : Array[Json5Value] = []
    self.skip_ws_and_comments()
    if self.peek() == ']' {
      let _ = self.bump()
      return J5Arr(elems)
    }
    while true {
      self.skip_ws_and_comments()
      if self.peek() == ']' {
        self.trailing_commas += 1
        let _ = self.bump()
        break
      }
      elems.push(self.parse_value(depth + 1))
      self.skip_ws_and_comments()
      if self.peek() == ',' {
        let _ = self.bump()
      } else if self.peek() == ']' {
        let _ = self.bump()
        break
      } else {
        raise UnexpectedToken(self.line, self.col)
      }
    }
    return J5Arr(elems)
  }
  if c == '"' || c == '\'' {
    return J5Str(self.parse_string())
  }
  if self.match_lit("null") {
    return J5Null
  }
  if self.match_lit("true") {
    return J5Bool(true)
  }
  if self.match_lit("false") {
    return J5Bool(false)
  }
  if c == '+' || c == '-' || c == '.' || is_digit(c) || c == 'I' || c == 'N' {
    return self.parse_number()
  }
  raise UnexpectedToken(self.line, self.col)
}

///|
pub struct Json5Result {
  ast : Json5Value
  comments : Int
  trailing_commas : Int
  unquoted_keys : Int
  hex_numbers : Int
}

///|
pub fn parse_json5(src : String) -> Json5Result raise Json5Error {
  let p : Json5Parser = {
    src,
    len: src.length(),
    pos: 0,
    line: 1,
    col: 1,
    comment_count: 0,
    trailing_commas: 0,
    unquoted_keys: 0,
    hex_numbers: 0,
  }
  let ast = p.parse_value(0)
  p.skip_ws_and_comments()
  if p.pos < p.len {
    raise TrailingGarbage(p.line, p.col)
  }
  {
    ast,
    comments: p.comment_count,
    trailing_commas: p.trailing_commas,
    unquoted_keys: p.unquoted_keys,
    hex_numbers: p.hex_numbers,
  }
}

///|
fn j5_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn j5_hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = j5_mix(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    acc = j5_mix(acc, s[i].to_int().to_uint64())
  }
  acc
}

///|
pub fn hash_json5_ast(v : Json5Value) -> UInt64 {
  fn walk(h : UInt64, node : Json5Value) -> UInt64 {
    match node {
      J5Null => j5_mix(h, 1UL)
      J5Bool(b) => j5_mix(h, if b { 2UL } else { 3UL })
      J5Int(n) => j5_mix(j5_mix(h, 4UL), n.reinterpret_as_uint64())
      J5Float(f) => j5_mix(j5_mix(h, 5UL), f.reinterpret_as_uint64())
      J5PosInf => j5_mix(h, 6UL)
      J5NegInf => j5_mix(h, 7UL)
      J5NaN => j5_mix(h, 8UL)
      J5Str(s) => j5_hash_str(j5_mix(h, 9UL), s)
      J5Arr(xs) => {
        let mut acc = j5_mix(h, 10UL + xs.length().to_uint64())
        for x in xs {
          acc = walk(acc, x)
        }
        acc
      }
      J5Obj(kvs) => {
        let mut acc = j5_mix(h, 11UL + kvs.length().to_uint64())
        for kv in kvs {
          acc = walk(j5_hash_str(acc, kv.0), kv.1)
        }
        acc
      }
    }
  }
  walk(14695981039346656037UL, v)
}
