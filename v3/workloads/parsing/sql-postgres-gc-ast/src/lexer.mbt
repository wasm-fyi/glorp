priv struct Lexer {
  src : String
  len : Int
  mut pos : Int
  mut line : Int
  mut col : Int
}

fn Lexer::new(src : String) -> Lexer {
  { src, len: src.length(), pos: 0, line: 1, col: 1 }
}

fn Lexer::peek(self : Lexer) -> Int {
  if self.pos < self.len {
    self.src.unsafe_get(self.pos).to_int()
  } else {
    -1
  }
}

fn Lexer::peek_at(self : Lexer, delta : Int) -> Int {
  let idx = self.pos + delta
  if idx >= 0 && idx < self.len {
    self.src.unsafe_get(idx).to_int()
  } else {
    -1
  }
}

fn Lexer::advance(self : Lexer) -> Int {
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

fn is_ident_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_ident_cont(c : Int) -> Bool {
  is_ident_start(c) || (c >= 48 && c <= 57) || c == 36
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_space(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn Lexer::slice(self : Lexer, start : Int, end : Int) -> String {
  let buf = StringBuilder(capacity=end - start)
  let mut i = start
  while i < end {
    buf.write_char(self.src.unsafe_get(i).to_int().unsafe_to_char())
    i = i + 1
  }
  buf.to_string()
}

fn Lexer::skip_ws_and_comments(self : Lexer) -> Unit raise SqlParseError {
  while self.pos < self.len {
    let c = self.peek()
    if is_space(c) {
      let _ = self.advance()
      continue
    }
    // Line comment: -- ...
    if c == 45 && self.peek_at(1) == 45 {
      let _ = self.advance()
      let _ = self.advance()
      while self.pos < self.len && self.peek() != 10 {
        let _ = self.advance()
      }
      continue
    }
    // Nested PostgreSQL block comment: /* ... /* ... */ ... */
    if c == 47 && self.peek_at(1) == 42 {
      let s_line = self.line
      let s_col = self.col
      let _ = self.advance()
      let _ = self.advance()
      let mut depth = 1
      while depth > 0 {
        if self.pos >= self.len {
          raise LexError(s_line, s_col, "unterminated block comment")
        }
        let ch = self.peek()
        if ch == 47 && self.peek_at(1) == 42 {
          let _ = self.advance()
          let _ = self.advance()
          depth = depth + 1
        } else if ch == 42 && self.peek_at(1) == 47 {
          let _ = self.advance()
          let _ = self.advance()
          depth = depth - 1
        } else {
          let _ = self.advance()
        }
      }
      continue
    }
    break
  }
}

fn Lexer::lex_string(self : Lexer, escape_mode : Bool) -> TokenKind raise SqlParseError {
  let s_line = self.line
  let s_col = self.col
  let _ = self.advance() // consume opening '\''
  let buf = StringBuilder()
  while self.pos < self.len {
    let c = self.advance()
    if c == 39 { // '\''
      if self.peek() == 39 {
        let _ = self.advance()
        buf.write_char('\'')
      } else {
        return StrLit(buf.to_string())
      }
    } else if escape_mode && c == 92 { // '\\'
      if self.pos >= self.len {
        raise LexError(s_line, s_col, "unterminated escape string")
      }
      let esc = self.advance()
      if esc == 110 {
        buf.write_char('\n')
      } else if esc == 116 {
        buf.write_char('\t')
      } else {
        buf.write_char(esc.unsafe_to_char())
      }
    } else {
      buf.write_char(c.unsafe_to_char())
    }
  }
  raise LexError(s_line, s_col, "unterminated string literal")
}

fn Lexer::lex_quoted_ident(self : Lexer) -> TokenKind raise SqlParseError {
  let s_line = self.line
  let s_col = self.col
  let _ = self.advance() // consume '"'
  let buf = StringBuilder()
  while self.pos < self.len {
    let c = self.advance()
    if c == 34 {
      if self.peek() == 34 {
        let _ = self.advance()
        buf.write_char('"')
      } else {
        return QuotedIdent(buf.to_string())
      }
    } else {
      buf.write_char(c.unsafe_to_char())
    }
  }
  raise LexError(s_line, s_col, "unterminated quoted identifier")
}

fn Lexer::lex_dollar(self : Lexer) -> TokenKind raise SqlParseError {
  let s_line = self.line
  let s_col = self.col
  let _ = self.advance() // consume '$'
  // Positional parameter $1, $2, ...
  if is_digit(self.peek()) {
    let mut n = 0
    while is_digit(self.peek()) {
      n = n * 10 + (self.advance() - 48)
    }
    return Param(n)
  }
  // Dollar-quoted string $$...$$ or $tag$...$tag$
  let tag_start = self.pos
  while self.pos < self.len && is_ident_cont(self.peek()) && self.peek() != 36 {
    let _ = self.advance()
  }
  if self.peek() != 36 {
    raise LexError(s_line, s_col, "invalid dollar tag")
  }
  let tag = self.slice(tag_start, self.pos)
  let _ = self.advance() // consume closing '$' of opening tag
  let tag_len = tag.length()
  let buf = StringBuilder()
  while self.pos < self.len {
    if self.peek() == 36 {
      // Check if closing $tag$ matches
      let mut ok = true
      let mut k = 0
      while k < tag_len {
        if self.peek_at(1 + k) != tag.unsafe_get(k).to_int() {
          ok = false
          break
        }
        k = k + 1
      }
      if ok && self.peek_at(1 + tag_len) == 36 {
        let mut m = 0
        while m < tag_len + 2 {
          let _ = self.advance()
          m = m + 1
        }
        return StrLit(buf.to_string())
      }
    }
    buf.write_char(self.advance().unsafe_to_char())
  }
  raise LexError(s_line, s_col, "unterminated dollar-quoted string")
}

fn Lexer::lex_number(self : Lexer) -> TokenKind {
  let start = self.pos
  let mut val : Int64 = 0L
  let mut is_float = false
  while is_digit(self.peek()) {
    let d = self.advance() - 48
    val = val * 10L + d.to_int64()
  }
  if self.peek() == 46 && is_digit(self.peek_at(1)) {
    is_float = true
    let _ = self.advance()
    while is_digit(self.peek()) {
      let _ = self.advance()
    }
  }
  let e = self.peek()
  if e == 101 || e == 69 {
    is_float = true
    let _ = self.advance()
    let s = self.peek()
    if s == 43 || s == 45 {
      let _ = self.advance()
    }
    while is_digit(self.peek()) {
      let _ = self.advance()
    }
  }
  if is_float {
    FloatLit(self.slice(start, self.pos))
  } else {
    IntLit(val)
  }
}

pub fn tokenize_all(src : String) -> (Array[Token], Array[(Int, Int, String)]) {
  let lx = Lexer::new(src)
  let tokens : Array[Token] = []
  let lex_errors : Array[(Int, Int, String)] = []
  while true {
    try {
      lx.skip_ws_and_comments()
      let start_off = lx.pos
      let start_line = lx.line
      let start_col = lx.col
      if lx.pos >= lx.len {
        tokens.push({
          kind: Eof,
          span: { line: start_line, col: start_col, offset: start_off, len: 0 },
        })
        break
      }
      let c = lx.peek()
      let kind : TokenKind = if (c == 69 || c == 101) && lx.peek_at(1) == 39 {
        let _ = lx.advance()
        lx.lex_string(true)
      } else if c == 39 {
        lx.lex_string(false)
      } else if c == 34 {
        lx.lex_quoted_ident()
      } else if c == 36 {
        lx.lex_dollar()
      } else if is_digit(c) {
        lx.lex_number()
      } else if is_ident_start(c) {
        let s0 = lx.pos
        while is_ident_cont(lx.peek()) {
          let _ = lx.advance()
        }
        keyword_or_ident(lx.slice(s0, lx.pos))
      } else {
        let _ = lx.advance()
        match c {
          40 => LParen
          41 => RParen
          91 => LBracket
          93 => RBracket
          44 => Comma
          46 => Dot
          59 => Semicolon
          43 => Plus
          42 => Star
          47 => Slash
          37 => Percent
          94 => Caret
          61 => Eq
          58 =>
            if lx.peek() == 58 {
              let _ = lx.advance()
              TypeCast
            } else {
              Colon
            }
          45 =>
            if lx.peek() == 62 {
              let _ = lx.advance()
              if lx.peek() == 62 {
                let _ = lx.advance()
                ArrowText
              } else {
                Arrow
              }
            } else {
              Minus
            }
          35 =>
            if lx.peek() == 62 {
              let _ = lx.advance()
              if lx.peek() == 62 {
                let _ = lx.advance()
                HashArrowText
              } else {
                HashArrow
              }
            } else {
              raise LexError(start_line, start_col, "unexpected '#'")
            }
          64 =>
            if lx.peek() == 62 {
              let _ = lx.advance()
              JsonContains
            } else {
              raise LexError(start_line, start_col, "unexpected '@'")
            }
          60 =>
            if lx.peek() == 64 {
              let _ = lx.advance()
              JsonContained
            } else if lx.peek() == 61 {
              let _ = lx.advance()
              Lte
            } else if lx.peek() == 62 {
              let _ = lx.advance()
              Neq
            } else {
              Lt
            }
          62 =>
            if lx.peek() == 61 {
              let _ = lx.advance()
              Gte
            } else {
              Gt
            }
          33 =>
            if lx.peek() == 61 {
              let _ = lx.advance()
              Neq
            } else if lx.peek() == 126 {
              let _ = lx.advance()
              RegexNotMatch
            } else {
              raise LexError(start_line, start_col, "unexpected '!'")
            }
          126 =>
            if lx.peek() == 42 {
              let _ = lx.advance()
              RegexIMatch
            } else {
              RegexMatch
            }
          63 =>
            if lx.peek() == 124 {
              let _ = lx.advance()
              JsonExistsAny
            } else if lx.peek() == 38 {
              let _ = lx.advance()
              JsonExistsAll
            } else {
              JsonExists
            }
          124 =>
            if lx.peek() == 124 {
              let _ = lx.advance()
              Concat
            } else {
              raise LexError(start_line, start_col, "unexpected '|'")
            }
          _ => raise LexError(start_line, start_col, "illegal character")
        }
      }
      tokens.push({
        kind,
        span: { line: start_line, col: start_col, offset: start_off, len: lx.pos - start_off },
      })
    } catch {
      LexError(l, c, msg) => {
        lex_errors.push((l, c, msg))
        // Recover by skipping to next semicolon or newline
        while lx.pos < lx.len && lx.peek() != 59 && lx.peek() != 10 {
          let _ = lx.advance()
        }
      }
      _ => break
    }
  }
  (tokens, lex_errors)
}
