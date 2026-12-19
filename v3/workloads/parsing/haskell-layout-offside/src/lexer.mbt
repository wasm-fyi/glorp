///|
pub enum TokKind {
  VarId(String)
  ConId(String)
  VarSym(String)
  ConSym(String)
  IntLit(Int64)
  FloatLit(String)
  StrLit(String)
  CharLit(Int)
  // Keywords
  KwModule
  KwImport
  KwWhere
  KwLet
  KwIn
  KwDo
  KwOf
  KwCase
  KwIf
  KwThen
  KwElse
  KwData
  KwNewtype
  KwType
  KwDeriving
  KwUnderscore
  // Punctuation / Reserved ops
  LParen
  RParen
  LBracket
  RBracket
  LBrace
  RBrace
  Comma
  Semi
  Backtick
  Backslash
  Pipe
  Eq
  Arrow      // ->
  LeftArrow  // <-
  FatArrow   // =>
  DoubleColon // ::
  At         // @
  DotDot     // ..
  // Virtual layout tokens
  VOpen
  VSemi
  VClose
  // Internal layout marker tokens (consumed by layout pass)
  LayoutStart(Int, Bool)
  Indent(Int)
  Eof
} derive(Eq)

///|
pub struct Token {
  kind : TokKind
  line : Int
  col : Int
}

///|
fn is_lower(c : Int) -> Bool {
  (c >= 'a' && c <= 'z') || c == '_'
}

///|
fn is_upper(c : Int) -> Bool {
  c >= 'A' && c <= 'Z'
}

///|
fn is_digit(c : Int) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_hex(c : Int) -> Bool {
  is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn is_ident_cont(c : Int) -> Bool {
  is_lower(c) || is_upper(c) || is_digit(c) || c == '\'' || c == '_'
}

///|
fn is_symbol_char(c : Int) -> Bool {
  c == '!' || c == '#' || c == '$' || c == '%' || c == '&' || c == '*' ||
  c == '+' || c == '.' || c == '/' || c == '<' || c == '=' || c == '>' ||
  c == '?' || c == '@' || c == '\\' || c == '^' || c == '|' || c == '-' ||
  c == '~' || c == ':'
}

///|
fn keyword_or_varid(s : String) -> TokKind {
  match s {
    "module" => KwModule
    "import" => KwImport
    "where" => KwWhere
    "let" => KwLet
    "in" => KwIn
    "do" => KwDo
    "of" => KwOf
    "case" => KwCase
    "if" => KwIf
    "then" => KwThen
    "else" => KwElse
    "data" => KwData
    "newtype" => KwNewtype
    "type" => KwType
    "deriving" => KwDeriving
    "_" => KwUnderscore
    _ => VarId(s)
  }
}

///|
fn sym_or_reserved(s : String) -> TokKind {
  match s {
    "=" => Eq
    "|" => Pipe
    "\\" => Backslash
    "->" => Arrow
    "<-" => LeftArrow
    "=>" => FatArrow
    "::" => DoubleColon
    "@" => At
    ".." => DotDot
    _ =>
      if s.length() > 0 && s[0].to_int() == ':' {
        ConSym(s)
      } else {
        VarSym(s)
      }
  }
}

///|
/// Tokenizes Haskell 2010 source into physical tokens with exact 1-based line and
/// tab-aware column positions (8-column tab stops).
pub fn lex_physical(src : String) -> Array[Token] {
  let toks : Array[Token] = []
  let len = src.length()
  let mut i = 0
  let mut line = 1
  let mut col = 1

  while i < len {
    let ch = src[i].to_int()
    if ch == ' ' {
      i += 1
      col += 1
      continue
    }
    if ch == '\t' {
      i += 1
      col = ((col - 1) / 8 + 1) * 8 + 1
      continue
    }
    if ch == '\r' {
      i += 1
      continue
    }
    if ch == '\n' {
      i += 1
      line += 1
      col = 1
      continue
    }
    // Line comment `--` (when followed by non-symbol or `--...` per Haskell 2010 dashes)
    if ch == '-' && i + 1 < len && src[i + 1].to_int() == '-' {
      let mut j = i + 2
      while j < len && src[j].to_int() == '-' {
        j += 1
      }
      if j >= len || !is_symbol_char(src[j].to_int()) {
        while i < len && src[i].to_int() != '\n' {
          i += 1
        }
        continue
      }
    }
    // Nested block comment `{- ... -}`
    if ch == '{' && i + 1 < len && src[i + 1].to_int() == '-' {
      let mut depth = 1
      i += 2
      col += 2
      while i < len && depth > 0 {
        let c = src[i].to_int()
        if c == '{' && i + 1 < len && src[i + 1].to_int() == '-' {
          depth += 1
          i += 2
          col += 2
        } else if c == '-' && i + 1 < len && src[i + 1].to_int() == '}' {
          depth -= 1
          i += 2
          col += 2
        } else if c == '\n' {
          i += 1
          line += 1
          col = 1
        } else if c == '\t' {
          i += 1
          col = ((col - 1) / 8 + 1) * 8 + 1
        } else {
          i += 1
          col += 1
        }
      }
      continue
    }

    let tok_line = line
    let tok_col = col

    // Single-char delimiters
    if ch == '(' {
      toks.push({ kind: LParen, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == ')' {
      toks.push({ kind: RParen, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == '[' {
      toks.push({ kind: LBracket, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == ']' {
      toks.push({ kind: RBracket, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == '{' {
      toks.push({ kind: LBrace, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == '}' {
      toks.push({ kind: RBrace, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == ',' {
      toks.push({ kind: Comma, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == ';' {
      toks.push({ kind: Semi, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }
    if ch == '`' {
      toks.push({ kind: Backtick, line: tok_line, col: tok_col })
      i += 1
      col += 1
      continue
    }

    // String literal
    if ch == '"' {
      i += 1
      col += 1
      let sb = StringBuilder()
      while i < len {
        let c = src[i].to_int()
        if c == '"' {
          i += 1
          col += 1
          break
        } else if c == '\\' && i + 1 < len {
          i += 1
          col += 1
          let esc = src[i].to_int()
          let out_c = match esc {
            'n' => '\n'
            't' => '\t'
            'r' => '\r'
            '\\' => '\\'
            '"' => '"'
            _ => Int::unsafe_to_char(esc)
          }
          sb.write_char(out_c)
          i += 1
          col += 1
        } else {
          sb.write_char(Int::unsafe_to_char(c))
          i += 1
          col += 1
        }
      }
      toks.push({ kind: StrLit(sb.to_string()), line: tok_line, col: tok_col })
      continue
    }

    // Char literal
    if ch == '\'' {
      i += 1
      col += 1
      let mut code = 0
      if i < len {
        let c = src[i].to_int()
        if c == '\\' && i + 1 < len {
          i += 1
          col += 1
          let esc = src[i].to_int()
          code = match esc {
            'n' => '\n'.to_int()
            't' => '\t'.to_int()
            'r' => '\r'.to_int()
            _ => esc
          }
          i += 1
          col += 1
        } else {
          code = c
          i += 1
          col += 1
        }
      }
      if i < len && src[i].to_int() == '\'' {
        i += 1
        col += 1
      }
      toks.push({ kind: CharLit(code), line: tok_line, col: tok_col })
      continue
    }

    // Numeric literal
    if is_digit(ch) {
      let start = i
      if ch == '0' && i + 1 < len && (src[i + 1].to_int() == 'x' || src[i + 1].to_int() == 'X') {
        i += 2
        col += 2
        let mut val = 0L
        while i < len && is_hex(src[i].to_int()) {
          let d = src[i].to_int()
          let dv = if d >= '0' && d <= '9' {
            d - '0'
          } else if d >= 'a' && d <= 'f' {
            10 + (d - 'a')
          } else {
            10 + (d - 'A')
          }
          val = (val << 4) | dv.to_int64()
          i += 1
          col += 1
        }
        toks.push({ kind: IntLit(val), line: tok_line, col: tok_col })
        continue
      }
      let mut val = 0L
      let mut is_float = false
      while i < len && is_digit(src[i].to_int()) {
        val = val * 10L + (src[i].to_int() - '0').to_int64()
        i += 1
        col += 1
      }
      if i + 1 < len && src[i].to_int() == '.' && is_digit(src[i + 1].to_int()) {
        is_float = true
        i += 1
        col += 1
        while i < len && is_digit(src[i].to_int()) {
          i += 1
          col += 1
        }
      }
      if is_float {
        toks.push({ kind: FloatLit(src[start:i].to_string()), line: tok_line, col: tok_col })
      } else {
        toks.push({ kind: IntLit(val), line: tok_line, col: tok_col })
      }
      continue
    }

    // Identifiers / Qualified identifiers
    if is_lower(ch) || is_upper(ch) {
      let start = i
      while i < len && is_ident_cont(src[i].to_int()) {
        i += 1
        col += 1
      }
      let word = src[start:i].to_string()
      let kind = if is_upper(ch) {
        // Check for qualified name ConId.var or ConId.Con
        if i + 1 < len && src[i].to_int() == '.' &&
          (is_lower(src[i + 1].to_int()) || is_upper(src[i + 1].to_int())) {
          i += 1
          col += 1
          let sub_start = i
          let sub_upper = is_upper(src[i].to_int())
          while i < len && is_ident_cont(src[i].to_int()) {
            i += 1
            col += 1
          }
          let full = word + "." + src[sub_start:i].to_string()
          if sub_upper { ConId(full) } else { VarId(full) }
        } else {
          ConId(word)
        }
      } else {
        keyword_or_varid(word)
      }
      toks.push({ kind, line: tok_line, col: tok_col })
      continue
    }

    // Operators / symbols
    if is_symbol_char(ch) {
      let start = i
      while i < len && is_symbol_char(src[i].to_int()) {
        i += 1
        col += 1
      }
      let s = src[start:i].to_string()
      toks.push({ kind: sym_or_reserved(s), line: tok_line, col: tok_col })
      continue
    }

    // Unknown fallback
    i += 1
    col += 1
  }

  toks.push({ kind: Eof, line, col })
  toks
}
