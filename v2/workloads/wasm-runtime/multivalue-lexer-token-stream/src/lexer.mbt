pub let tok_eof : Int = 0
pub let tok_ident : Int = 1
pub let tok_kw : Int = 2
pub let tok_int : Int = 3
pub let tok_float : Int = 4
pub let tok_string : Int = 5
pub let tok_char : Int = 6
pub let tok_op : Int = 7
pub let tok_punct : Int = 8
pub let tok_error : Int = 9

fn is_space(b : Byte) -> Bool {
  let c = b.to_int()
  c == 32 || c == 9 || c == 13 || c == 10
}

fn is_digit(b : Byte) -> Bool {
  let c = b.to_int()
  c >= 48 && c <= 57
}

fn is_hex_digit(b : Byte) -> Bool {
  let c = b.to_int()
  (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102)
}

fn is_ident_start(b : Byte) -> Bool {
  let c = b.to_int()
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_ident_cont(b : Byte) -> Bool {
  is_ident_start(b) || is_digit(b)
}

fn eq_kw(src : Bytes, start : Int, len : Int, kw : Bytes) -> Bool {
  if len != kw.length() {
    return false
  }
  for i = 0; i < len; i = i + 1 {
    if src[start + i] != kw[i] {
      return false
    }
  }
  true
}

fn is_keyword(src : Bytes, start : Int, len : Int) -> Bool {
  match len {
    2 => eq_kw(src, start, len, b"fn") || eq_kw(src, start, len, b"if")
    3 =>
      eq_kw(src, start, len, b"let") ||
      eq_kw(src, start, len, b"mut") ||
      eq_kw(src, start, len, b"for") ||
      eq_kw(src, start, len, b"pub")
    4 =>
      eq_kw(src, start, len, b"else") ||
      eq_kw(src, start, len, b"enum") ||
      eq_kw(src, start, len, b"true")
    5 =>
      eq_kw(src, start, len, b"while") ||
      eq_kw(src, start, len, b"match") ||
      eq_kw(src, start, len, b"false")
    6 => eq_kw(src, start, len, b"return") || eq_kw(src, start, len, b"struct")
    _ => false
  }
}

/// Skips whitespace, // line comments, and nested /* ... */ block comments.
/// Returns (next_pos, next_line) directly as a multi-value 2-tuple.
pub fn skip_ws_and_comments(
  src : Bytes,
  pos_in : Int,
  end : Int,
  line_in : Int,
) -> (Int, Int) {
  let mut pos = pos_in
  let mut line = line_in
  while pos < end {
    let b = src[pos]
    if is_space(b) {
      if b == b'\n' {
        line = line + 1
      }
      pos = pos + 1
    } else if b == b'/' && pos + 1 < end && src[pos + 1] == b'/' {
      pos = pos + 2
      while pos < end && src[pos] != b'\n' {
        pos = pos + 1
      }
    } else if b == b'/' && pos + 1 < end && src[pos + 1] == b'*' {
      pos = pos + 2
      let mut depth = 1
      while pos < end && depth > 0 {
        if src[pos] == b'\n' {
          line = line + 1
          pos = pos + 1
        } else if src[pos] == b'/' && pos + 1 < end && src[pos + 1] == b'*' {
          depth = depth + 1
          pos = pos + 2
        } else if src[pos] == b'*' && pos + 1 < end && src[pos + 1] == b'/' {
          depth = depth - 1
          pos = pos + 2
        } else {
          pos = pos + 1
        }
      }
    } else {
      break
    }
  }
  (pos, line)
}

/// Scans integer (decimal/0x/0b/0o with _) or floating-point literal.
/// Returns (tag, start, len, line) on the stack.
pub fn scan_number(
  src : Bytes,
  start : Int,
  end : Int,
  line : Int,
) -> (Int, Int, Int, Int) {
  let mut pos = start
  let mut is_float = false

  if src[pos] == b'0' && pos + 1 < end {
    let p1 = src[pos + 1]
    if p1 == b'x' || p1 == b'X' {
      pos = pos + 2
      let mut digits = 0
      while pos < end && (is_hex_digit(src[pos]) || src[pos] == b'_') {
        if src[pos] != b'_' {
          digits = digits + 1
        }
        pos = pos + 1
      }
      let tag = if digits > 0 { tok_int } else { tok_error }
      return (tag, start, pos - start, line)
    } else if p1 == b'b' || p1 == b'B' {
      pos = pos + 2
      let mut digits = 0
      while pos < end && (src[pos] == b'0' || src[pos] == b'1' || src[pos] == b'_') {
        if src[pos] != b'_' {
          digits = digits + 1
        }
        pos = pos + 1
      }
      let tag = if digits > 0 { tok_int } else { tok_error }
      return (tag, start, pos - start, line)
    }
  }

  while pos < end && (is_digit(src[pos]) || src[pos] == b'_') {
    pos = pos + 1
  }

  if pos + 1 < end && src[pos] == b'.' && is_digit(src[pos + 1]) {
    is_float = true
    pos = pos + 1
    while pos < end && (is_digit(src[pos]) || src[pos] == b'_') {
      pos = pos + 1
    }
  }

  if pos < end && (src[pos] == b'e' || src[pos] == b'E') {
    is_float = true
    pos = pos + 1
    if pos < end && (src[pos] == b'+' || src[pos] == b'-') {
      pos = pos + 1
    }
    let mut exp_digits = 0
    while pos < end && (is_digit(src[pos]) || src[pos] == b'_') {
      if src[pos] != b'_' {
        exp_digits = exp_digits + 1
      }
      pos = pos + 1
    }
    if exp_digits == 0 {
      return (tok_error, start, pos - start, line)
    }
  }

  (if is_float { tok_float } else { tok_int }, start, pos - start, line)
}

/// Scans string ("...") or character ('...') literal with backslash escape support.
/// Returns (tag, start, len, line) on the stack.
pub fn scan_quoted(
  src : Bytes,
  start : Int,
  end : Int,
  line : Int,
  quote : Byte,
) -> (Int, Int, Int, Int) {
  let mut pos = start + 1
  let mut closed = false
  while pos < end {
    let b = src[pos]
    if b == b'\\' {
      if pos + 1 < end {
        pos = pos + 2
      } else {
        pos = pos + 1
        break
      }
    } else if b == quote {
      pos = pos + 1
      closed = true
      break
    } else if b == b'\n' {
      break
    } else {
      pos = pos + 1
    }
  }
  let ok_tag = if quote == b'"' { tok_string } else { tok_char }
  (if closed { ok_tag } else { tok_error }, start, pos - start, line)
}

/// Scans identifier or keyword. Returns (tag, start, len, line) on the stack.
pub fn scan_ident_or_kw(
  src : Bytes,
  start : Int,
  end : Int,
  line : Int,
) -> (Int, Int, Int, Int) {
  let mut pos = start + 1
  while pos < end && is_ident_cont(src[pos]) {
    pos = pos + 1
  }
  let len = pos - start
  let tag = if is_keyword(src, start, len) { tok_kw } else { tok_ident }
  (tag, start, len, line)
}

/// Scans 1/2/3-character operators and punctuation delimiters.
/// Returns (tag, start, len, line) on the stack.
pub fn scan_op_or_punct(
  src : Bytes,
  start : Int,
  end : Int,
  line : Int,
) -> (Int, Int, Int, Int) {
  let b0 = src[start].to_int()
  let b1 = if start + 1 < end { src[start + 1].to_int() } else { -1 }
  let b2 = if start + 2 < end { src[start + 2].to_int() } else { -1 }

  // Punctuation delimiters: ( ) { } [ ] , ;
  if b0 == 40 || b0 == 41 || b0 == 123 || b0 == 125 || b0 == 91 || b0 == 93 || b0 == 44 || b0 == 59 {
    return (tok_punct, start, 1, line)
  }

  // 3-char operators: <<=, >>=, ...
  if (b0 == 60 && b1 == 60 && b2 == 61) ||
    (b0 == 62 && b1 == 62 && b2 == 61) ||
    (b0 == 46 && b1 == 46 && b2 == 46) {
    return (tok_op, start, 3, line)
  }

  // 2-char operators: ==, !=, <=, >=, &&, ||, ->, =>, ::, +=, -=, *=, /=, <<, >>, ..
  if (b0 == 61 && (b1 == 61 || b1 == 62)) ||
    (b0 == 33 && b1 == 61) ||
    (b0 == 60 && (b1 == 61 || b1 == 60)) ||
    (b0 == 62 && (b1 == 61 || b1 == 62)) ||
    (b0 == 38 && b1 == 38) ||
    (b0 == 124 && b1 == 124) ||
    (b0 == 45 && (b1 == 62 || b1 == 61)) ||
    (b0 == 58 && b1 == 58) ||
    ((b0 == 43 || b0 == 42 || b0 == 47) && b1 == 61) ||
    (b0 == 46 && b1 == 46) {
    return (tok_op, start, 2, line)
  }

  // Single-char operators: + - * / % = < > ! & | ^ ~ : . ?
  if b0 == 43 ||
    b0 == 45 ||
    b0 == 42 ||
    b0 == 47 ||
    b0 == 37 ||
    b0 == 61 ||
    b0 == 60 ||
    b0 == 62 ||
    b0 == 33 ||
    b0 == 38 ||
    b0 == 124 ||
    b0 == 94 ||
    b0 == 126 ||
    b0 == 58 ||
    b0 == 46 ||
    b0 == 63 {
    return (tok_op, start, 1, line)
  }

  (tok_error, start, 1, line)
}

/// Zero-allocation stack-only multi-value lexer entry point.
/// Returns (tag, start, len, line) directly as Wasm multi-value results.
pub fn next_token(
  src : Bytes,
  pos_in : Int,
  end : Int,
  line_in : Int,
) -> (Int, Int, Int, Int) {
  let (pos, line) = skip_ws_and_comments(src, pos_in, end, line_in)
  if pos >= end {
    return (tok_eof, pos, 0, line)
  }
  let b = src[pos]
  if is_ident_start(b) {
    scan_ident_or_kw(src, pos, end, line)
  } else if is_digit(b) {
    scan_number(src, pos, end, line)
  } else if b == b'"' || b == b'\'' {
    scan_quoted(src, pos, end, line, b)
  } else {
    scan_op_or_punct(src, pos, end, line)
  }
}
