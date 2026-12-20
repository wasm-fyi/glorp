// CSS3 Syntax Level 3 Tokenizer

priv enum CssTokKind {
  Ident(String)
  Function(String)
  AtKeyword(String)
  Hash(String)
  Str(String)
  Number(Double)
  Percentage(Double)
  Dimension(Double, String)
  Colon
  Semicolon
  Comma
  LBrace
  RBrace
  LParen
  RParen
  LBracket
  RBracket
  Delim(Int)
  Whitespace
  Eof
}

priv struct CssToken {
  kind : CssTokKind
  line : Int
  col : Int
}

fn is_css_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13 || c == 12
}

fn is_css_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_css_name_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c >= 128
}

fn is_css_name(c : Int) -> Bool {
  is_css_name_start(c) || is_css_digit(c) || c == 45
}

fn is_hex_digit(c : Int) -> Bool {
  is_css_digit(c) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102)
}

priv struct CssLexer {
  src : String
  len : Int
  mut pos : Int
  mut line : Int
  mut col : Int
}

fn CssLexer::new(src : String) -> CssLexer {
  { src, len: src.length(), pos: 0, line: 1, col: 1 }
}

fn CssLexer::peek(self : CssLexer) -> Int {
  if self.pos < self.len {
    self.src.unsafe_get(self.pos).to_int()
  } else {
    -1
  }
}

fn CssLexer::peek_at(self : CssLexer, off : Int) -> Int {
  let i = self.pos + off
  if i >= 0 && i < self.len {
    self.src.unsafe_get(i).to_int()
  } else {
    -1
  }
}

fn CssLexer::advance(self : CssLexer) -> Int {
  if self.pos >= self.len {
    return -1
  }
  let c = self.src.unsafe_get(self.pos).to_int()
  self.pos = self.pos + 1
  if c == 10 {
    self.line = self.line + 1
    self.col = 1
  } else {
    self.col = self.col + 1
  }
  c
}

fn CssLexer::starts_ident(self : CssLexer) -> Bool {
  let c0 = self.peek()
  if is_css_name_start(c0) {
    return true
  }
  if c0 == 45 {
    let c1 = self.peek_at(1)
    return is_css_name_start(c1) || c1 == 45
  }
  false
}

fn CssLexer::starts_number(self : CssLexer) -> Bool {
  let c0 = self.peek()
  if is_css_digit(c0) {
    return true
  }
  if c0 == 46 {
    return is_css_digit(self.peek_at(1))
  }
  if c0 == 43 || c0 == 45 {
    let c1 = self.peek_at(1)
    return is_css_digit(c1) || (c1 == 46 && is_css_digit(self.peek_at(2)))
  }
  false
}

fn CssLexer::consume_name(self : CssLexer) -> String {
  let buf = StringBuilder(capacity=16)
  while self.pos < self.len {
    let c = self.peek()
    if is_css_name(c) {
      let _ = self.advance()
      buf.write_char(c.unsafe_to_char())
    } else {
      break
    }
  }
  buf.to_string()
}

fn CssLexer::consume_number(self : CssLexer) -> Double {
  let mut sign = 1.0
  let c0 = self.peek()
  if c0 == 45 {
    sign = -1.0
    let _ = self.advance()
  } else if c0 == 43 {
    let _ = self.advance()
  }
  let mut int_part = 0.0
  while is_css_digit(self.peek()) {
    int_part = int_part * 10.0 + (self.advance() - 48).to_double()
  }
  let mut frac_part = 0.0
  let mut frac_div = 1.0
  if self.peek() == 46 && is_css_digit(self.peek_at(1)) {
    let _ = self.advance()
    while is_css_digit(self.peek()) {
      frac_part = frac_part * 10.0 + (self.advance() - 48).to_double()
      frac_div = frac_div * 10.0
    }
  }
  sign * (int_part + frac_part / frac_div)
}

fn tokenize_css(src : String) -> Array[CssToken] {
  let lex = CssLexer::new(src)
  let out : Array[CssToken] = []

  while lex.pos < lex.len {
    // Strip comments /* ... */
    if lex.peek() == 47 && lex.peek_at(1) == 42 {
      let _ = lex.advance()
      let _ = lex.advance()
      while lex.pos < lex.len {
        if lex.peek() == 42 && lex.peek_at(1) == 47 {
          let _ = lex.advance()
          let _ = lex.advance()
          break
        }
        let _ = lex.advance()
      }
      continue
    }

    let line = lex.line
    let col = lex.col
    let c = lex.peek()

    if is_css_ws(c) {
      while is_css_ws(lex.peek()) {
        let _ = lex.advance()
      }
      out.push({ kind: Whitespace, line, col })
      continue
    }

    if c == 34 || c == 39 {
      let quote = lex.advance()
      let buf = StringBuilder(capacity=16)
      while lex.pos < lex.len {
        let ch = lex.advance()
        if ch == quote {
          break
        }
        if ch == 92 && lex.pos < lex.len {
          buf.write_char(lex.advance().unsafe_to_char())
        } else {
          buf.write_char(ch.unsafe_to_char())
        }
      }
      out.push({ kind: Str(buf.to_string()), line, col })
      continue
    }

    if c == 35 {
      let _ = lex.advance()
      if is_css_name(lex.peek()) || is_hex_digit(lex.peek()) {
        let hname = lex.consume_name()
        out.push({ kind: Hash(hname), line, col })
      } else {
        out.push({ kind: Delim(35), line, col })
      }
      continue
    }

    if c == 64 {
      let _ = lex.advance()
      if lex.starts_ident() {
        let kw = lex.consume_name()
        out.push({ kind: AtKeyword(kw), line, col })
      } else {
        out.push({ kind: Delim(64), line, col })
      }
      continue
    }

    if lex.starts_number() {
      let v = lex.consume_number()
      if lex.peek() == 37 {
        let _ = lex.advance()
        out.push({ kind: Percentage(v), line, col })
      } else if lex.starts_ident() {
        let unit = lex.consume_name()
        out.push({ kind: Dimension(v, unit), line, col })
      } else {
        out.push({ kind: Number(v), line, col })
      }
      continue
    }

    if lex.starts_ident() {
      let name = lex.consume_name()
      if lex.peek() == 40 {
        let _ = lex.advance()
        out.push({ kind: Function(name), line, col })
      } else {
        out.push({ kind: Ident(name), line, col })
      }
      continue
    }

    let _ = lex.advance()
    let kind = match c {
      58 => Colon
      59 => Semicolon
      44 => Comma
      123 => LBrace
      125 => RBrace
      40 => LParen
      41 => RParen
      91 => LBracket
      93 => RBracket
      _ => Delim(c)
    }
    out.push({ kind, line, col })
  }

  out.push({ kind: Eof, line: lex.line, col: lex.col })
  out
}
