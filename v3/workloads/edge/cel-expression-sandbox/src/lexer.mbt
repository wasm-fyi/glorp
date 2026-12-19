// Complete CEL Lexer supporting int64, uint64, double, raw/escaped strings, bytes, and operators

priv suberror CelLexError {
  UnexpectedChar(Int, Int)
  UnterminatedString(Int)
  InvalidNumber(Int)
  InvalidEscape(Int)
}

priv struct Lexer {
  src : String
  len : Int
  mut pos : Int
}

fn Lexer::new(src : String) -> Lexer {
  { src, len: src.length(), pos: 0 }
}

fn Lexer::peek(self : Lexer) -> Int {
  if self.pos < self.len {
    self.src.code_unit_at(self.pos).to_int()
  } else {
    -1
  }
}

fn Lexer::peek_at(self : Lexer, offset : Int) -> Int {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.len {
    self.src.code_unit_at(idx).to_int()
  } else {
    -1
  }
}

fn Lexer::advance(self : Lexer) -> Int {
  let c = self.peek()
  if self.pos < self.len {
    self.pos = self.pos + 1
  }
  c
}

fn is_ascii_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_hex_digit(c : Int) -> Bool {
  (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102)
}

fn hex_val(c : Int) -> Int {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    c - 87
  }
}

fn is_ident_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_ident_part(c : Int) -> Bool {
  is_ident_start(c) || is_ascii_digit(c)
}

fn Lexer::skip_ws_and_comments(self : Lexer) -> Unit {
  while self.pos < self.len {
    let c = self.peek()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      self.pos = self.pos + 1
    } else if c == 47 && self.peek_at(1) == 47 {
      // // line comment
      self.pos = self.pos + 2
      while self.pos < self.len && self.peek() != 10 {
        self.pos = self.pos + 1
      }
    } else {
      break
    }
  }
}

fn Lexer::read_string(self : Lexer, quote : Int, raw : Bool) -> String raise CelLexError {
  let start = self.pos
  let buf = StringBuilder::new(size_hint=32)
  while self.pos < self.len {
    let c = self.advance()
    if c == quote {
      return buf.to_string()
    }
    if !raw && c == 92 {
      // backslash escape
      if self.pos >= self.len {
        raise UnterminatedString(start)
      }
      let esc = self.advance()
      match esc {
        110 => buf.write_char('\n')
        114 => buf.write_char('\r')
        116 => buf.write_char('\t')
        92 => buf.write_char('\\')
        34 => buf.write_char('"')
        39 => buf.write_char('\'')
        48 => buf.write_char('\u{0}')
        120 => {
          // \xHH
          let h1 = self.advance()
          let h2 = self.advance()
          if !is_hex_digit(h1) || !is_hex_digit(h2) {
            raise InvalidEscape(self.pos)
          }
          let v = (hex_val(h1) << 4) | hex_val(h2)
          buf.write_char(Int::unsafe_to_char(v))
        }
        _ => raise InvalidEscape(self.pos)
      }
    } else {
      buf.write_char(Int::unsafe_to_char(c))
    }
  }
  raise UnterminatedString(start)
}

fn Lexer::read_bytes(self : Lexer, quote : Int, raw : Bool) -> Array[Byte] raise CelLexError {
  let s = self.read_string(quote, raw)
  let out : Array[Byte] = []
  for i = 0; i < s.length(); i = i + 1 {
    out.push((s.code_unit_at(i).to_int() & 0xFF).to_byte())
  }
  out
}

fn Lexer::read_number(self : Lexer) -> TokenKind raise CelLexError {
  let start = self.pos
  // Hex integer 0x...
  if self.peek() == 48 && (self.peek_at(1) == 120 || self.peek_at(1) == 88) {
    self.pos = self.pos + 2
    let mut uval : UInt64 = 0UL
    let mut digits = 0
    while is_hex_digit(self.peek()) {
      uval = (uval << 4) | hex_val(self.advance()).to_uint64()
      digits = digits + 1
    }
    if digits == 0 {
      raise InvalidNumber(start)
    }
    if self.peek() == 117 || self.peek() == 85 {
      let _ = self.advance()
      return TokUint(uval)
    }
    return TokInt(uval.reinterpret_as_int64())
  }

  let mut int_part : UInt64 = 0UL
  let mut is_float = false
  while is_ascii_digit(self.peek()) {
    int_part = int_part * 10UL + (self.advance() - 48).to_uint64()
  }

  let mut frac_part = 0.0
  let mut frac_scale = 0.1
  if self.peek() == 46 && is_ascii_digit(self.peek_at(1)) {
    is_float = true
    let _ = self.advance()
    while is_ascii_digit(self.peek()) {
      frac_part = frac_part + (self.advance() - 48).to_double() * frac_scale
      frac_scale = frac_scale * 0.1
    }
  }

  let mut exp_val = 0
  let mut exp_neg = false
  if self.peek() == 101 || self.peek() == 69 {
    is_float = true
    let _ = self.advance()
    if self.peek() == 45 {
      exp_neg = true
      let _ = self.advance()
    } else if self.peek() == 43 {
      let _ = self.advance()
    }
    let mut exp_digits = 0
    while is_ascii_digit(self.peek()) {
      exp_val = exp_val * 10 + (self.advance() - 48)
      exp_digits = exp_digits + 1
    }
    if exp_digits == 0 {
      raise InvalidNumber(start)
    }
  }

  if is_float {
    let mut f = int_part.to_double() + frac_part
    if exp_val > 0 {
      let mut pow10 = 1.0
      for i = 0; i < exp_val; i = i + 1 {
        pow10 = pow10 * 10.0
      }
      f = if exp_neg { f / pow10 } else { f * pow10 }
    }
    return TokDouble(f)
  }

  if self.peek() == 117 || self.peek() == 85 {
    let _ = self.advance()
    return TokUint(int_part)
  }
  TokInt(int_part.reinterpret_as_int64())
}

fn Lexer::tokenize(self : Lexer) -> Array[Token] raise CelLexError {
  let tokens : Array[Token] = []
  while true {
    self.skip_ws_and_comments()
    let pos = self.pos
    if self.pos >= self.len {
      tokens.push({ kind: TokEof, pos })
      break
    }
    let c = self.peek()
    // Raw strings r"..." / R'...' or byte literals b"..." / br"..."
    if (c == 114 || c == 82) && (self.peek_at(1) == 34 || self.peek_at(1) == 39) {
      let _ = self.advance()
      let q = self.advance()
      let s = self.read_string(q, true)
      tokens.push({ kind: TokString(s), pos })
      continue
    }
    if (c == 98 || c == 66) && (self.peek_at(1) == 34 || self.peek_at(1) == 39) {
      let _ = self.advance()
      let q = self.advance()
      let bs = self.read_bytes(q, false)
      tokens.push({ kind: TokBytes(bs), pos })
      continue
    }
    if c == 34 || c == 39 {
      let q = self.advance()
      let s = self.read_string(q, false)
      tokens.push({ kind: TokString(s), pos })
      continue
    }
    if is_ascii_digit(c) {
      let nk = self.read_number()
      tokens.push({ kind: nk, pos })
      continue
    }
    if is_ident_start(c) {
      let buf = StringBuilder::new(size_hint=16)
      while is_ident_part(self.peek()) {
        buf.write_char(Int::unsafe_to_char(self.advance()))
      }
      let ident = buf.to_string()
      let kind = match ident {
        "true" => TokBool(true)
        "false" => TokBool(false)
        "null" => TokNull
        "in" => TokIn
        _ => TokIdent(ident)
      }
      tokens.push({ kind, pos })
      continue
    }

    let _ = self.advance()
    match c {
      124 =>
        if self.peek() == 124 {
          let _ = self.advance()
          tokens.push({ kind: TokOr, pos })
        } else {
          raise UnexpectedChar(pos, c)
        }
      38 =>
        if self.peek() == 38 {
          let _ = self.advance()
          tokens.push({ kind: TokAnd, pos })
        } else {
          raise UnexpectedChar(pos, c)
        }
      61 =>
        if self.peek() == 61 {
          let _ = self.advance()
          tokens.push({ kind: TokEq, pos })
        } else {
          raise UnexpectedChar(pos, c)
        }
      33 =>
        if self.peek() == 61 {
          let _ = self.advance()
          tokens.push({ kind: TokNe, pos })
        } else {
          tokens.push({ kind: TokBang, pos })
        }
      60 =>
        if self.peek() == 61 {
          let _ = self.advance()
          tokens.push({ kind: TokLe, pos })
        } else {
          tokens.push({ kind: TokLt, pos })
        }
      62 =>
        if self.peek() == 61 {
          let _ = self.advance()
          tokens.push({ kind: TokGe, pos })
        } else {
          tokens.push({ kind: TokGt, pos })
        }
      43 => tokens.push({ kind: TokPlus, pos })
      45 => tokens.push({ kind: TokMinus, pos })
      42 => tokens.push({ kind: TokStar, pos })
      47 => tokens.push({ kind: TokSlash, pos })
      37 => tokens.push({ kind: TokPercent, pos })
      63 => tokens.push({ kind: TokQuestion, pos })
      58 => tokens.push({ kind: TokColon, pos })
      46 => tokens.push({ kind: TokDot, pos })
      44 => tokens.push({ kind: TokComma, pos })
      40 => tokens.push({ kind: TokLParen, pos })
      41 => tokens.push({ kind: TokRParen, pos })
      91 => tokens.push({ kind: TokLBracket, pos })
      93 => tokens.push({ kind: TokRBracket, pos })
      123 => tokens.push({ kind: TokLBrace, pos })
      125 => tokens.push({ kind: TokRBrace, pos })
      _ => raise UnexpectedChar(pos, c)
    }
  }
  tokens
}
