///|
pub enum RTokKind {
  Eof
  Ident(String)
  Lifetime(String)
  IntLit(Int64)
  StrLit(String)
  // Keywords
  KwAs
  KwFor
  KwWhere
  KwImpl
  KwDyn
  KwFn
  KwUnsafe
  KwExtern
  KwConst
  KwMut
  KwType
  KwTrait
  KwStruct
  KwUse
  KwSelf
  KwSuper
  KwCrate
  KwTrue
  KwFalse
  KwMove
  // Punctuation & Operators
  ColonColon // ::
  Colon // :
  Semi // ;
  Comma // ,
  Dot // .
  DotDot // ..
  DotDotDot // ...
  Arrow // ->
  FatArrow // =>
  Lt // <
  Gt // >
  Shl // <<
  Shr // >>
  Eq // =
  Plus // +
  Minus // -
  Star // *
  Slash // /
  Amp // &
  Pipe // |
  Bang // !
  Question // ?
  Tilde // ~
  Underscore // _
  LParen
  RParen
  LBrace
  RBrace
  LBracket
  RBracket
}

///|
pub struct RTok {
  kind : RTokKind
  line : Int
  col : Int
}

///|
fn is_ident_start(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn is_ident_cont(c : UInt16) -> Bool {
  is_ident_start(c) || (c >= '0' && c <= '9')
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_hex_digit(c : UInt16) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn kw_or_ident(s : String) -> RTokKind {
  match s {
    "as" => KwAs
    "for" => KwFor
    "where" => KwWhere
    "impl" => KwImpl
    "dyn" => KwDyn
    "fn" => KwFn
    "unsafe" => KwUnsafe
    "extern" => KwExtern
    "const" => KwConst
    "mut" => KwMut
    "type" => KwType
    "trait" => KwTrait
    "struct" => KwStruct
    "use" => KwUse
    "self" => KwSelf
    "super" => KwSuper
    "crate" => KwCrate
    "true" => KwTrue
    "false" => KwFalse
    "move" => KwMove
    "_" => Underscore
    _ => Ident(s)
  }
}

///|
pub fn lex_rust(src : String) -> Array[RTok] raise RustSyntaxError {
  let out : Array[RTok] = []
  let n = src.length()
  let mut i = 0
  let mut line = 1
  let mut col = 1

  while i < n {
    let c = src[i]
    if c == ' ' || c == '\t' || c == '\r' {
      i += 1
      col += 1
      continue
    }
    if c == '\n' {
      i += 1
      line += 1
      col = 1
      continue
    }
    // Line comment
    if c == '/' && i + 1 < n && src[i + 1] == '/' {
      i += 2
      col += 2
      while i < n && src[i] != '\n' {
        i += 1
        col += 1
      }
      continue
    }
    // Block comment (nested)
    if c == '/' && i + 1 < n && src[i + 1] == '*' {
      let sl = line
      let sc = col
      i += 2
      col += 2
      let mut depth = 1
      while i < n && depth > 0 {
        if i + 1 < n && src[i] == '/' && src[i + 1] == '*' {
          depth += 1
          i += 2
          col += 2
        } else if i + 1 < n && src[i] == '*' && src[i + 1] == '/' {
          depth -= 1
          i += 2
          col += 2
        } else {
          if src[i] == '\n' {
            line += 1
            col = 1
          } else {
            col += 1
          }
          i += 1
        }
      }
      if depth > 0 {
        raise RustLexError("unterminated block comment", sl, sc)
      }
      continue
    }

    let tl = line
    let tc = col

    // Raw identifier r#ident
    if c == 'r' && i + 1 < n && src[i + 1] == '#' {
      i += 2
      col += 2
      if i >= n || !is_ident_start(src[i]) {
        raise RustLexError("expected identifier after r#", tl, tc)
      }
      let buf = StringBuilder(capacity=32)
      buf.write_string("r#")
      while i < n && is_ident_cont(src[i]) {
        buf.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: Ident(buf.to_string()), line: tl, col: tc })
      continue
    }

    // Identifiers and keywords
    if is_ident_start(c) {
      let buf = StringBuilder(capacity=32)
      while i < n && is_ident_cont(src[i]) {
        buf.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: kw_or_ident(buf.to_string()), line: tl, col: tc })
      continue
    }

    // Lifetime `'a` or `'_` or char literal `'x'`
    if c == '\'' {
      i += 1
      col += 1
      if i < n && src[i] == '\'' {
        raise RustLexError("empty char literal", tl, tc)
      }
      if i < n && src[i] == '\\' {
        // escaped char literal
        i += 1
        col += 1
        if i < n {
          i += 1
          col += 1
        }
        while i < n && src[i] != '\'' {
          i += 1
          col += 1
        }
        if i < n {
          i += 1
          col += 1
        }
        out.push({ kind: StrLit("char"), line: tl, col: tc })
        continue
      }
      if i < n && is_ident_start(src[i]) {
        let buf = StringBuilder(capacity=32)
        while i < n && is_ident_cont(src[i]) {
          buf.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        if i < n && src[i] == '\'' {
          i += 1
          col += 1
          out.push({ kind: StrLit(buf.to_string()), line: tl, col: tc })
        } else {
          out.push({ kind: Lifetime(buf.to_string()), line: tl, col: tc })
        }
        continue
      }
      raise RustLexError("invalid lifetime or char", tl, tc)
    }

    // String literal
    if c == '"' {
      i += 1
      col += 1
      let buf = StringBuilder(capacity=32)
      while i < n && src[i] != '"' {
        if src[i] == '\\' && i + 1 < n {
          i += 1
          col += 1
          buf.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        } else {
          if src[i] == '\n' {
            line += 1
            col = 1
          } else {
            col += 1
          }
          buf.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
        }
      }
      if i >= n {
        raise RustLexError("unterminated string", tl, tc)
      }
      i += 1
      col += 1
      out.push({ kind: StrLit(buf.to_string()), line: tl, col: tc })
      continue
    }

    // Numbers
    if is_digit(c) {
      let mut val : Int64 = 0L
      if c == '0' && i + 1 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') {
        i += 2
        col += 2
        while i < n && (is_hex_digit(src[i]) || src[i] == '_') {
          let ch = src[i]
          if ch != '_' {
            let d = if ch >= '0' && ch <= '9' {
              (ch.to_int() - '0'.to_int()).to_int64()
            } else if ch >= 'a' && ch <= 'f' {
              (ch.to_int() - 'a'.to_int() + 10).to_int64()
            } else {
              (ch.to_int() - 'A'.to_int() + 10).to_int64()
            }
            val = val * 16L + d
          }
          i += 1
          col += 1
        }
      } else {
        while i < n && (is_digit(src[i]) || src[i] == '_') {
          if src[i] != '_' {
            val = val * 10L + (src[i].to_int() - '0'.to_int()).to_int64()
          }
          i += 1
          col += 1
        }
      }
      // Optional suffix like usize, u8, i32
      if i < n && is_ident_start(src[i]) {
        while i < n && is_ident_cont(src[i]) {
          i += 1
          col += 1
        }
      }
      out.push({ kind: IntLit(val), line: tl, col: tc })
      continue
    }

    // Multi-char punctuation
    if c == ':' && i + 1 < n && src[i + 1] == ':' {
      out.push({ kind: ColonColon, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '-' && i + 1 < n && src[i + 1] == '>' {
      out.push({ kind: Arrow, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '=' && i + 1 < n && src[i + 1] == '>' {
      out.push({ kind: FatArrow, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '<' && i + 1 < n && src[i + 1] == '<' {
      out.push({ kind: Lt, line: tl, col: tc })
      out.push({ kind: Lt, line: tl, col: tc + 1 })
      i += 2
      col += 2
      continue
    }
    if c == '>' && i + 1 < n && src[i + 1] == '>' {
      out.push({ kind: Gt, line: tl, col: tc })
      out.push({ kind: Gt, line: tl, col: tc + 1 })
      i += 2
      col += 2
      continue
    }
    if c == '.' && i + 2 < n && src[i + 1] == '.' && src[i + 2] == '.' {
      out.push({ kind: DotDotDot, line: tl, col: tc })
      i += 3
      col += 3
      continue
    }
    if c == '.' && i + 1 < n && src[i + 1] == '.' {
      out.push({ kind: DotDot, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }

    let kind = match c {
      ':' => Colon
      ';' => Semi
      ',' => Comma
      '.' => Dot
      '<' => Lt
      '>' => Gt
      '=' => Eq
      '+' => Plus
      '-' => Minus
      '*' => Star
      '/' => Slash
      '&' => Amp
      '|' => Pipe
      '!' => Bang
      '?' => Question
      '~' => Tilde
      '(' => LParen
      ')' => RParen
      '{' => LBrace
      '}' => RBrace
      '[' => LBracket
      ']' => RBracket
      _ => raise RustLexError("unexpected char", tl, tc)
    }
    out.push({ kind, line: tl, col: tc })
    i += 1
    col += 1
  }

  out.push({ kind: Eof, line, col })
  out
}
