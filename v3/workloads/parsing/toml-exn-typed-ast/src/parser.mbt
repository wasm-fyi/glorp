///|
pub struct TomlParser {
  src : String
  n : Int
  mut pos : Int
  mut line : Int
  mut col : Int
}

///|
pub fn TomlParser::new(src : String) -> TomlParser {
  { src, n: src.length(), pos: 0, line: 1, col: 1 }
}

///|
fn TomlParser::eof(self : TomlParser) -> Bool {
  self.pos >= self.n
}

///|
fn TomlParser::peek(self : TomlParser) -> UInt16 {
  if self.pos < self.n {
    self.src[self.pos]
  } else {
    '\u0000'
  }
}

///|
fn TomlParser::peek_at(self : TomlParser, off : Int) -> UInt16 {
  let idx = self.pos + off
  if idx < self.n {
    self.src[idx]
  } else {
    '\u0000'
  }
}

///|
fn TomlParser::advance(self : TomlParser) -> UInt16 {
  let c = self.peek()
  if self.pos < self.n {
    self.pos += 1
    if c == '\n' {
      self.line += 1
      self.col = 1
    } else {
      self.col += 1
    }
  }
  c
}

///|
fn TomlParser::skip_ws(self : TomlParser) -> Unit {
  while !self.eof() {
    let c = self.peek()
    if c == ' ' || c == '\t' {
      ignore(self.advance())
    } else {
      break
    }
  }
}

///|
fn TomlParser::skip_ws_and_comments_nl(self : TomlParser) -> Unit {
  while !self.eof() {
    let c = self.peek()
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      ignore(self.advance())
    } else if c == '#' {
      while !self.eof() && self.peek() != '\n' {
        ignore(self.advance())
      }
    } else {
      break
    }
  }
}

///|
fn TomlParser::skip_line_comment(self : TomlParser) -> Unit {
  self.skip_ws()
  if self.peek() == '#' {
    while !self.eof() && self.peek() != '\n' {
      ignore(self.advance())
    }
  }
}

///|
fn TomlParser::expect_newline_or_eof(self : TomlParser) -> Unit raise TomlError {
  self.skip_line_comment()
  if self.eof() {
    return
  }
  let c = self.peek()
  if c == '\r' && self.peek_at(1) == '\n' {
    ignore(self.advance())
    ignore(self.advance())
    return
  }
  if c == '\n' {
    ignore(self.advance())
    return
  }
  raise SyntaxError("expected newline or comment", self.line, self.col)
}

///|
fn is_bare_key_char(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-'
}

///|
fn is_hex(c : UInt16) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn hex_val(c : UInt16) -> Int {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else {
    c.to_int() - 'A'.to_int() + 10
  }
}

///|
fn TomlParser::parse_escape(self : TomlParser, sb : StringBuilder) -> Unit raise TomlError {
  let sl = self.line
  let sc = self.col
  if self.eof() {
    raise InvalidEscape("trailing backslash", sl, sc)
  }
  let esc = self.advance()
  match esc {
    'b' => sb.write_char('\u0008')
    't' => sb.write_char('\t')
    'n' => sb.write_char('\n')
    'f' => sb.write_char('\u000c')
    'r' => sb.write_char('\r')
    '"' => sb.write_char('"')
    '\\' => sb.write_char('\\')
    'u' => {
      let mut cp = 0
      for k = 0; k < 4; k = k + 1 {
        if self.eof() || !is_hex(self.peek()) {
          raise InvalidEscape("invalid \\uXXXX escape", sl, sc)
        }
        cp = (cp << 4) | hex_val(self.advance())
      }
      sb.write_char(Int::unsafe_to_char(cp))
    }
    'U' => {
      let mut cp = 0
      for k = 0; k < 8; k = k + 1 {
        if self.eof() || !is_hex(self.peek()) {
          raise InvalidEscape("invalid \\UXXXXXXXX escape", sl, sc)
        }
        cp = (cp << 4) | hex_val(self.advance())
      }
      if cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) {
        raise InvalidEscape("unicode scalar out of range", sl, sc)
      }
      sb.write_char(Int::unsafe_to_char(cp))
    }
    _ => raise InvalidEscape("unknown escape sequence", sl, sc)
  }
}

///|
fn TomlParser::parse_basic_string(self : TomlParser) -> String raise TomlError {
  let sl = self.line
  let sc = self.col
  ignore(self.advance()) // '"'
  if self.peek() == '"' && self.peek_at(1) == '"' {
    // Multiline basic string
    ignore(self.advance())
    ignore(self.advance())
    if self.peek() == '\r' && self.peek_at(1) == '\n' {
      ignore(self.advance())
      ignore(self.advance())
    } else if self.peek() == '\n' {
      ignore(self.advance())
    }
    let sb = StringBuilder(capacity=64)
    while !self.eof() {
      if self.peek() == '"' && self.peek_at(1) == '"' && self.peek_at(2) == '"' {
        ignore(self.advance())
        ignore(self.advance())
        ignore(self.advance())
        // Up to 2 additional quotes allowed before closing
        let mut extra = 0
        while self.peek() == '"' && extra < 2 {
          sb.write_char('"')
          ignore(self.advance())
          extra += 1
        }
        return sb.to_string()
      }
      let c = self.peek()
      if c == '\\' {
        ignore(self.advance())
        // Line-ending backslash trims whitespace & newlines
        let mut j = 0
        let mut is_trim = false
        while self.pos + j < self.n {
          let ch = self.peek_at(j)
          if ch == ' ' || ch == '\t' || ch == '\r' {
            j += 1
          } else if ch == '\n' {
            is_trim = true
            break
          } else {
            break
          }
        }
        if is_trim {
          while !self.eof() {
            let ch = self.peek()
            if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
              ignore(self.advance())
            } else {
              break
            }
          }
        } else {
          self.parse_escape(sb)
        }
      } else {
        ignore(self.advance())
        sb.write_char(Int::unsafe_to_char(c.to_int()))
      }
    }
    raise UnterminatedString("unterminated multiline basic string", sl, sc)
  }

  let sb = StringBuilder(capacity=32)
  while !self.eof() {
    let c = self.peek()
    if c == '"' {
      ignore(self.advance())
      return sb.to_string()
    }
    if c == '\n' || c == '\r' {
      raise UnterminatedString("newline in single-line basic string", sl, sc)
    }
    if c == '\\' {
      ignore(self.advance())
      self.parse_escape(sb)
    } else {
      ignore(self.advance())
      sb.write_char(Int::unsafe_to_char(c.to_int()))
    }
  }
  raise UnterminatedString("unterminated basic string", sl, sc)
}

///|
fn TomlParser::parse_literal_string(self : TomlParser) -> String raise TomlError {
  let sl = self.line
  let sc = self.col
  ignore(self.advance()) // '\''
  if self.peek() == '\'' && self.peek_at(1) == '\'' {
    ignore(self.advance())
    ignore(self.advance())
    if self.peek() == '\r' && self.peek_at(1) == '\n' {
      ignore(self.advance())
      ignore(self.advance())
    } else if self.peek() == '\n' {
      ignore(self.advance())
    }
    let sb = StringBuilder(capacity=64)
    while !self.eof() {
      if self.peek() == '\'' && self.peek_at(1) == '\'' && self.peek_at(2) == '\'' {
        ignore(self.advance())
        ignore(self.advance())
        ignore(self.advance())
        let mut extra = 0
        while self.peek() == '\'' && extra < 2 {
          sb.write_char('\'')
          ignore(self.advance())
          extra += 1
        }
        return sb.to_string()
      }
      let c = self.advance()
      sb.write_char(Int::unsafe_to_char(c.to_int()))
    }
    raise UnterminatedString("unterminated multiline literal string", sl, sc)
  }

  let sb = StringBuilder(capacity=32)
  while !self.eof() {
    let c = self.peek()
    if c == '\'' {
      ignore(self.advance())
      return sb.to_string()
    }
    if c == '\n' || c == '\r' {
      raise UnterminatedString("newline in literal string", sl, sc)
    }
    ignore(self.advance())
    sb.write_char(Int::unsafe_to_char(c.to_int()))
  }
  raise UnterminatedString("unterminated literal string", sl, sc)
}

///|
fn TomlParser::parse_key_segment(self : TomlParser) -> String raise TomlError {
  self.skip_ws()
  let sl = self.line
  let sc = self.col
  let c = self.peek()
  if c == '"' {
    if self.peek_at(1) == '"' && self.peek_at(2) == '"' {
      raise SyntaxError("multiline strings cannot be keys", sl, sc)
    }
    return self.parse_basic_string()
  }
  if c == '\'' {
    if self.peek_at(1) == '\'' && self.peek_at(2) == '\'' {
      raise SyntaxError("multiline literal strings cannot be keys", sl, sc)
    }
    return self.parse_literal_string()
  }
  if !is_bare_key_char(c) {
    raise SyntaxError("expected key", sl, sc)
  }
  let sb = StringBuilder(capacity=16)
  while !self.eof() && is_bare_key_char(self.peek()) {
    sb.write_char(Int::unsafe_to_char(self.advance().to_int()))
  }
  sb.to_string()
}

///|
fn TomlParser::parse_dotted_key(self : TomlParser) -> Array[String] raise TomlError {
  let parts : Array[String] = []
  parts.push(self.parse_key_segment())
  while true {
    self.skip_ws()
    if self.peek() == '.' {
      ignore(self.advance())
      parts.push(self.parse_key_segment())
    } else {
      break
    }
  }
  parts
}

///|
fn validate_underscores(raw : String, base : Int, line : Int, col : Int) -> Unit raise TomlError {
  let n = raw.length()
  if n == 0 {
    raise InvalidNumber("empty number", line, col)
  }
  if raw[0] == '_' || raw[n - 1] == '_' {
    raise InvalidNumber("leading or trailing underscore", line, col)
  }
  let mut prev_us = false
  for i = 0; i < n; i = i + 1 {
    let c = raw[i]
    if c == '_' {
      if prev_us {
        raise InvalidNumber("consecutive underscores", line, col)
      }
      prev_us = true
    } else {
      prev_us = false
      if base == 16 && !is_hex(c) {
        raise InvalidNumber("invalid hex digit", line, col)
      } else if base == 8 && (c < '0' || c > '7') {
        raise InvalidNumber("invalid octal digit", line, col)
      } else if base == 2 && (c != '0' && c != '1') {
        raise InvalidNumber("invalid binary digit", line, col)
      } else if base == 10 && (c < '0' || c > '9') {
        raise InvalidNumber("invalid decimal digit", line, col)
      }
    }
  }
}

///|
fn is_digit_c(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn TomlParser::parse_number_or_datetime(self : TomlParser) -> TomlValue raise TomlError {
  let sl = self.line
  let sc = self.col
  let sb = StringBuilder(capacity=32)
  while !self.eof() {
    let c = self.peek()
    if c == ' ' {
      // Allow single space separating RFC 3339 date and time (e.g. `1979-05-27 07:32:00`)
      let s_so_far = sb.to_string()
      if s_so_far.length() == 10 &&
        s_so_far[4] == '-' &&
        s_so_far[7] == '-' &&
        is_digit_c(self.peek_at(1)) &&
        is_digit_c(self.peek_at(2)) &&
        self.peek_at(3) == ':' {
        sb.write_char(' ')
        ignore(self.advance())
        continue
      }
      break
    }
    if c == '\t' || c == '\r' || c == '\n' || c == ',' || c == ']' || c == '}' || c == '#' {
      break
    }
    sb.write_char(Int::unsafe_to_char(self.advance().to_int()))
  }
  let tok = sb.to_string()
  if tok == "true" {
    return TBool(true)
  }
  if tok == "false" {
    return TBool(false)
  }
  if tok == "inf" || tok == "+inf" || tok == "-inf" || tok == "nan" || tok == "+nan" || tok == "-nan" {
    return TFloat(tok)
  }

  // Date / Time / DateTime check
  let mut has_dash_mid = false
  let mut has_colon = false
  for i = 0; i < tok.length(); i = i + 1 {
    if tok[i] == '-' && i > 0 {
      has_dash_mid = true
    }
    if tok[i] == ':' {
      has_colon = true
    }
  }
  if has_colon || (has_dash_mid && tok.length() >= 8 && tok[4] == '-') {
    // Validate basic RFC 3339 structure
    if has_dash_mid {
      if tok.length() < 10 || tok[4] != '-' || tok[7] != '-' {
        raise InvalidDateTime("malformed RFC 3339 date", sl, sc)
      }
      for k in [0, 1, 2, 3, 5, 6, 8, 9] {
        if !is_digit_c(tok[k]) {
          raise InvalidDateTime("non-digit in RFC 3339 date", sl, sc)
        }
      }
    }
    if has_colon {
      // Find first ':'
      let mut ci = -1
      for i = 0; i < tok.length(); i = i + 1 {
        if tok[i] == ':' {
          ci = i
          break
        }
      }
      if ci < 2 || !is_digit_c(tok[ci - 1]) || !is_digit_c(tok[ci - 2]) {
        raise InvalidDateTime("malformed RFC 3339 time", sl, sc)
      }
    }
    return TDateTime(tok)
  }

  // Prefixed integer (0x, 0o, 0b)
  if tok.length() >= 2 && tok[0] == '0' && (tok[1] == 'x' || tok[1] == 'o' || tok[1] == 'b') {
    let base = match tok[1] {
      'x' => 16
      'o' => 8
      _ => 2
    }
    let body_sb = StringBuilder(capacity=tok.length())
    for i = 2; i < tok.length(); i = i + 1 {
      body_sb.write_char(Int::unsafe_to_char(tok[i].to_int()))
    }
    let body = body_sb.to_string()
    validate_underscores(body, base, sl, sc)
    let mut v : Int64 = 0L
    for i = 0; i < body.length(); i = i + 1 {
      if body[i] != '_' {
        v = v * base.to_int64() + hex_val(body[i]).to_int64()
      }
    }
    return TInt(v)
  }

  // Check if float ('.' or 'e'/'E')
  let mut is_float = false
  for i = 0; i < tok.length(); i = i + 1 {
    if tok[i] == '.' || tok[i] == 'e' || tok[i] == 'E' {
      is_float = true
      break
    }
  }
  if is_float {
    if tok[0] == '.' || tok[tok.length() - 1] == '.' {
      raise InvalidNumber("float cannot start or end with '.'", sl, sc)
    }
    return TFloat(tok)
  }

  // Decimal integer
  let mut sign : Int64 = 1L
  let mut start = 0
  if tok[0] == '+' {
    start = 1
  } else if tok[0] == '-' {
    sign = -1L
    start = 1
  }
  let body_sb = StringBuilder(capacity=tok.length())
  for i = start; i < tok.length(); i = i + 1 {
    body_sb.write_char(Int::unsafe_to_char(tok[i].to_int()))
  }
  let body = body_sb.to_string()
  validate_underscores(body, 10, sl, sc)
  if body.length() > 1 && body[0] == '0' {
    raise InvalidNumber("leading zero in decimal integer", sl, sc)
  }
  let mut v : Int64 = 0L
  for i = 0; i < body.length(); i = i + 1 {
    if body[i] != '_' {
      v = v * 10L + (body[i].to_int() - '0'.to_int()).to_int64()
    }
  }
  TInt(sign * v)
}

///|
fn insert_dotted_value(
  root : TomlTable,
  keys : Array[String],
  val : TomlValue,
  line : Int,
  col : Int,
) -> Unit raise TomlError {
  let mut cur = root
  for i = 0; i < keys.length() - 1; i = i + 1 {
    let k = keys[i]
    match cur.entries.get(k) {
      None => {
        let sub = TomlTable::new(DottedDefined)
        cur.entries.set(k, TTable(sub))
        cur.order.push(k)
        cur = sub
      }
      Some(TTable(sub)) => {
        match sub.origin {
          InlineClosed =>
            raise ClosedInlineTable("cannot extend closed inline table '" + k + "'", line, col)
          ExplicitHeader =>
            raise TableRedefinition("cannot reopen explicit table '" + k + "' via dotted key", line, col)
          _ => ()
        }
        cur = sub
      }
      Some(_) =>
        raise DuplicateKey("key '" + k + "' is not a table", line, col)
    }
  }
  let leaf = keys[keys.length() - 1]
  match cur.entries.get(leaf) {
    Some(_) => raise DuplicateKey("duplicate key '" + leaf + "'", line, col)
    None => {
      cur.entries.set(leaf, val)
      cur.order.push(leaf)
    }
  }
}

///|
fn TomlParser::parse_value(self : TomlParser) -> TomlValue raise TomlError {
  self.skip_ws()
  let sl = self.line
  let sc = self.col
  if self.eof() {
    raise SyntaxError("expected value", sl, sc)
  }
  let c = self.peek()
  if c == '"' {
    return TString(self.parse_basic_string())
  }
  if c == '\'' {
    return TString(self.parse_literal_string())
  }
  if c == '[' {
    ignore(self.advance())
    let arr : Array[TomlValue] = []
    while true {
      self.skip_ws_and_comments_nl()
      if self.peek() == ']' {
        ignore(self.advance())
        return TArray(arr)
      }
      arr.push(self.parse_value())
      self.skip_ws_and_comments_nl()
      if self.peek() == ',' {
        ignore(self.advance())
      } else if self.peek() == ']' {
        ignore(self.advance())
        return TArray(arr)
      } else {
        raise SyntaxError("expected ',' or ']' in array", self.line, self.col)
      }
    }
    return TArray(arr)
  }
  if c == '{' {
    ignore(self.advance())
    let tbl = TomlTable::new(InlineClosed)
    self.skip_ws()
    if self.peek() == '}' {
      ignore(self.advance())
      return TTable(tbl)
    }
    while true {
      let kl = self.line
      let kc = self.col
      let keys = self.parse_dotted_key()
      self.skip_ws()
      if self.peek() != '=' {
        raise SyntaxError("expected '=' in inline table", self.line, self.col)
      }
      ignore(self.advance())
      let v = self.parse_value()
      insert_dotted_value(tbl, keys, v, kl, kc)
      self.skip_ws()
      if self.peek() == ',' {
        ignore(self.advance())
        self.skip_ws()
      } else if self.peek() == '}' {
        ignore(self.advance())
        return TTable(tbl)
      } else {
        raise SyntaxError("expected ',' or '}' in inline table", self.line, self.col)
      }
    }
    return TTable(tbl)
  }
  self.parse_number_or_datetime()
}

///|
fn navigate_table_header(
  root : TomlTable,
  keys : Array[String],
  is_array_table : Bool,
  line : Int,
  col : Int,
) -> TomlTable raise TomlError {
  let mut cur = root
  for i = 0; i < keys.length() - 1; i = i + 1 {
    let k = keys[i]
    match cur.entries.get(k) {
      None => {
        let sub = TomlTable::new(Implicit)
        cur.entries.set(k, TTable(sub))
        cur.order.push(k)
        cur = sub
      }
      Some(TTable(sub)) => {
        match sub.origin {
          InlineClosed =>
            raise ClosedInlineTable("cannot extend inline table '" + k + "'", line, col)
          _ => ()
        }
        cur = sub
      }
      Some(TArrayOfTables(arr)) => {
        if arr.length() == 0 {
          raise TableRedefinition("empty array of tables", line, col)
        }
        cur = arr[arr.length() - 1]
      }
      Some(_) =>
        raise TableRedefinition("key '" + k + "' already defined as non-table", line, col)
    }
  }
  let last = keys[keys.length() - 1]
  if is_array_table {
    match cur.entries.get(last) {
      None => {
        let elem = TomlTable::new(ExplicitHeader)
        cur.entries.set(last, TArrayOfTables([elem]))
        cur.order.push(last)
        elem
      }
      Some(TArrayOfTables(arr)) => {
        let elem = TomlTable::new(ExplicitHeader)
        arr.push(elem)
        elem
      }
      Some(_) =>
        raise TableRedefinition("cannot redefine '" + last + "' as array of tables", line, col)
    }
  } else {
    match cur.entries.get(last) {
      None => {
        let sub = TomlTable::new(ExplicitHeader)
        cur.entries.set(last, TTable(sub))
        cur.order.push(last)
        sub
      }
      Some(TTable(sub)) => {
        match sub.origin {
          Implicit => {
            sub.origin = ExplicitHeader
            sub
          }
          ExplicitHeader =>
            raise TableRedefinition("table '[" + last + "]' redefined", line, col)
          DottedDefined =>
            raise TableRedefinition("table '[" + last + "]' already defined via dotted key", line, col)
          InlineClosed =>
            raise ClosedInlineTable("cannot reopen inline table '" + last + "'", line, col)
          ArrayTableRoot =>
            raise TableRedefinition("cannot redefine array-of-tables as table", line, col)
        }
      }
      Some(_) =>
        raise TableRedefinition("key '" + last + "' is not a table", line, col)
    }
  }
}

///|
pub fn TomlParser::parse_document(self : TomlParser) -> TomlTable raise TomlError {
  let root = TomlTable::new(ExplicitHeader)
  let mut active_table = root

  while true {
    self.skip_ws_and_comments_nl()
    if self.eof() {
      break
    }
    let sl = self.line
    let sc = self.col
    if self.peek() == '[' {
      ignore(self.advance())
      let is_arr = self.peek() == '['
      if is_arr {
        ignore(self.advance())
      }
      let keys = self.parse_dotted_key()
      self.skip_ws()
      if is_arr {
        if self.peek() != ']' || self.peek_at(1) != ']' {
          raise SyntaxError("expected ']]'", self.line, self.col)
        }
        ignore(self.advance())
        ignore(self.advance())
      } else {
        if self.peek() != ']' {
          raise SyntaxError("expected ']'", self.line, self.col)
        }
        ignore(self.advance())
      }
      self.expect_newline_or_eof()
      active_table = navigate_table_header(root, keys, is_arr, sl, sc)
    } else {
      let keys = self.parse_dotted_key()
      self.skip_ws()
      if self.peek() != '=' {
        raise SyntaxError("expected '=' after key", self.line, self.col)
      }
      ignore(self.advance())
      let v = self.parse_value()
      self.expect_newline_or_eof()
      insert_dotted_value(active_table, keys, v, sl, sc)
    }
  }
  root
}
