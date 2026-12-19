///|
pub enum TokenKind {
  Eof
  Bang
  Dollar
  Amp
  LParen
  RParen
  Spread
  Colon
  Eq
  At
  LBracket
  RBracket
  LBrace
  Pipe
  RBrace
  Name(String)
  IntLit(Int)
  FloatLit(String)
  StringLit(String)
  LexError(String)
}

///|
fn is_name_start(c : UInt16) -> Bool {
  (c >= 'a'.to_int().to_uint16() && c <= 'z'.to_int().to_uint16()) ||
  (c >= 'A'.to_int().to_uint16() && c <= 'Z'.to_int().to_uint16()) ||
  c == '_'.to_int().to_uint16()
}

///|
fn is_name_cont(c : UInt16) -> Bool {
  is_name_start(c) || (c >= '0'.to_int().to_uint16() && c <= '9'.to_int().to_uint16())
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0'.to_int().to_uint16() && c <= '9'.to_int().to_uint16()
}

///|
pub fn tokenize(src : String) -> Array[TokenKind] {
  let tokens : Array[TokenKind] = []
  let len = src.length()
  let mut i = 0

  while i < len {
    let c = src[i]
    // Ignored whitespace, BOM, and commas
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ',' || c == 0xFEFF {
      i += 1
      continue
    }
    // Comments '#' to end of line
    if c == '#' {
      while i < len && src[i] != '\n' && src[i] != '\r' {
        i += 1
      }
      continue
    }
    if c == '!' { tokens.push(Bang); i += 1; continue }
    if c == '$' { tokens.push(Dollar); i += 1; continue }
    if c == '&' { tokens.push(Amp); i += 1; continue }
    if c == '(' { tokens.push(LParen); i += 1; continue }
    if c == ')' { tokens.push(RParen); i += 1; continue }
    if c == ':' { tokens.push(Colon); i += 1; continue }
    if c == '=' { tokens.push(Eq); i += 1; continue }
    if c == '@' { tokens.push(At); i += 1; continue }
    if c == '[' { tokens.push(LBracket); i += 1; continue }
    if c == ']' { tokens.push(RBracket); i += 1; continue }
    if c == '{' { tokens.push(LBrace); i += 1; continue }
    if c == '|' { tokens.push(Pipe); i += 1; continue }
    if c == '}' { tokens.push(RBrace); i += 1; continue }

    if c == '.' {
      if i + 2 < len && src[i + 1] == '.' && src[i + 2] == '.' {
        tokens.push(Spread)
        i += 3
        continue
      } else {
        tokens.push(LexError("unexpected dot"))
        return tokens
      }
    }

    if c == '"' {
      // Check block string """
      if i + 2 < len && src[i + 1] == '"' && src[i + 2] == '"' {
        i += 3
        let start = i
        while i + 2 < len && !(src[i] == '"' && src[i + 1] == '"' && src[i + 2] == '"') {
          i += 1
        }
        if i + 2 >= len {
          tokens.push(LexError("unterminated block string"))
          return tokens
        }
        let s = src[start:i].to_string()
        tokens.push(StringLit(s))
        i += 3
        continue
      } else {
        i += 1
        let start = i
        while i < len && src[i] != '"' && src[i] != '\n' && src[i] != '\r' {
          if src[i] == '\\' && i + 1 < len {
            i += 2
          } else {
            i += 1
          }
        }
        if i >= len || src[i] != '"' {
          tokens.push(LexError("unterminated string"))
          return tokens
        }
        let s = src[start:i].to_string()
        tokens.push(StringLit(s))
        i += 1
        continue
      }
    }

    if c == '-' || is_digit(c) {
      let start = i
      let mut neg = false
      if c == '-' {
        neg = true
        i += 1
      }
      if i >= len || !is_digit(src[i]) {
        tokens.push(LexError("invalid number"))
        return tokens
      }
      let mut int_val = 0
      while i < len && is_digit(src[i]) {
        int_val = int_val * 10 + (src[i].to_int() - '0'.to_int())
        i += 1
      }
      let mut is_float = false
      if i < len && src[i] == '.' {
        is_float = true
        i += 1
        while i < len && is_digit(src[i]) {
          i += 1
        }
      }
      if i < len && (src[i] == 'e' || src[i] == 'E') {
        is_float = true
        i += 1
        if i < len && (src[i] == '+' || src[i] == '-') {
          i += 1
        }
        while i < len && is_digit(src[i]) {
          i += 1
        }
      }
      if is_float {
        tokens.push(FloatLit(src[start:i].to_string()))
      } else {
        tokens.push(IntLit(if neg { -int_val } else { int_val }))
      }
      continue
    }

    if is_name_start(c) {
      let start = i
      i += 1
      while i < len && is_name_cont(src[i]) {
        i += 1
      }
      tokens.push(Name(src[start:i].to_string()))
      continue
    }

    tokens.push(LexError("unexpected character"))
    return tokens
  }

  tokens.push(Eof)
  tokens
}
