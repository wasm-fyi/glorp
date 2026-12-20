///|
pub enum TokKind {
  Eof
  // Identifiers & Literals
  Ident(String)
  IntLit(Int)
  FloatLit(String)
  StrLit(String)
  TemplateNoSub(String)
  TemplateHead(String)
  TemplateMid(String)
  TemplateTail(String)
  // Keywords
  KwExport
  KwImport
  KwFrom
  KwInterface
  KwType
  KwExtends
  KwImplements
  KwClass
  KwConstructor
  KwPublic
  KwPrivate
  KwProtected
  KwReadonly
  KwAsync
  KwAwait
  KwFunction
  KwConst
  KwLet
  KwVar
  KwReturn
  KwIf
  KwElse
  KwWhile
  KwFor
  KwOf
  KwIn
  KwTry
  KwCatch
  KwFinally
  KwThrow
  KwNew
  KwAs
  KwKeyof
  KwTypeof
  KwInfer
  KwBreak
  KwContinue
  KwEnum
  KwTrue
  KwFalse
  KwNull
  KwUndefined
  KwVoid
  KwNever
  KwUnknown
  KwAny
  KwString
  KwNumber
  KwBoolean
  KwBigInt
  // Punctuation
  LParen
  RParen
  LBrace
  RBrace
  LBracket
  RBracket
  Comma
  Semi
  Colon
  Dot
  Spread
  Question
  OptChain
  Arrow
  // Operators
  Plus
  Minus
  Star
  StarStar
  Slash
  Percent
  Bang
  Tilde
  Pipe
  PipePipe
  Amp
  AmpAmp
  Caret
  Nullish
  Eq
  EqEq
  EqEqEq
  BangEq
  BangEqEq
  Lt
  LtEq
  Gt
  GtEq
  Shl
  Shr
  PlusEq
  MinusEq
  StarEq
  SlashEq
}

///|
pub struct Token {
  kind : TokKind
  line : Int
  col : Int
}

///|
fn is_ident_start(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$'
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
fn is_hex(c : UInt16) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn keyword_or_ident(s : String) -> TokKind {
  match s {
    "export" => KwExport
    "import" => KwImport
    "from" => KwFrom
    "interface" => KwInterface
    "type" => KwType
    "extends" => KwExtends
    "implements" => KwImplements
    "class" => KwClass
    "constructor" => KwConstructor
    "public" => KwPublic
    "private" => KwPrivate
    "protected" => KwProtected
    "readonly" => KwReadonly
    "async" => KwAsync
    "await" => KwAwait
    "function" => KwFunction
    "const" => KwConst
    "let" => KwLet
    "var" => KwVar
    "return" => KwReturn
    "if" => KwIf
    "else" => KwElse
    "while" => KwWhile
    "for" => KwFor
    "of" => KwOf
    "in" => KwIn
    "try" => KwTry
    "catch" => KwCatch
    "finally" => KwFinally
    "throw" => KwThrow
    "new" => KwNew
    "as" => KwAs
    "keyof" => KwKeyof
    "typeof" => KwTypeof
    "infer" => KwInfer
    "break" => KwBreak
    "continue" => KwContinue
    "enum" => KwEnum
    "true" => KwTrue
    "false" => KwFalse
    "null" => KwNull
    "undefined" => KwUndefined
    "void" => KwVoid
    "never" => KwNever
    "unknown" => KwUnknown
    "any" => KwAny
    "string" => KwString
    "number" => KwNumber
    "boolean" => KwBoolean
    "bigint" => KwBigInt
    _ => Ident(s)
  }
}

///|
/// Tokenizes a TypeScript-subset source string, handling nested template literal
/// expressions, comments, escape sequences, and raising TsError::LexError on errors.
pub fn lex_typescript(src : String) -> Array[Token] raise TsError {
  let out : Array[Token] = []
  let n = src.length()
  let mut i = 0
  let mut line = 1
  let mut col = 1
  // Stack of brace depths for active `${...}` template literal interpolations
  let tpl_brace_stack : Array[Int] = []
  let mut brace_depth = 0

  while i < n {
    let c = src[i]
    // Whitespace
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

    // Comments
    if c == '/' && i + 1 < n && src[i + 1] == '/' {
      i += 2
      col += 2
      while i < n && src[i] != '\n' {
        i += 1
        col += 1
      }
      continue
    }
    if c == '/' && i + 1 < n && src[i + 1] == '*' {
      let sline = line
      let scol = col
      i += 2
      col += 2
      let mut closed = false
      while i + 1 < n {
        if src[i] == '*' && src[i + 1] == '/' {
          i += 2
          col += 2
          closed = true
          break
        }
        if src[i] == '\n' {
          line += 1
          col = 1
        } else {
          col += 1
        }
        i += 1
      }
      if !closed {
        raise LexError("unterminated block comment", sline, scol)
      }
      continue
    }

    let tok_line = line
    let tok_col = col

    // Identifiers and keywords
    if is_ident_start(c) {
      let start = i
      while i < n && is_ident_cont(src[i]) {
        i += 1
        col += 1
      }
      let text = src[start:i].to_owned()
      out.push({ kind: keyword_or_ident(text), line: tok_line, col: tok_col })
      continue
    }

    // Numbers: hex 0x..., decimal integers with optional '_', and floats
    if is_digit(c) {
      let start = i
      if c == '0' && i + 1 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') {
        i += 2
        col += 2
        let mut val = 0
        let mut digits = 0
        while i < n && (is_hex(src[i]) || src[i] == '_') {
          let hc = src[i]
          if hc != '_' {
            let d = if hc >= '0' && hc <= '9' {
              hc.to_int() - '0'.to_int()
            } else if hc >= 'a' && hc <= 'f' {
              hc.to_int() - 'a'.to_int() + 10
            } else {
              hc.to_int() - 'A'.to_int() + 10
            }
            val = (val << 4) | d
            digits += 1
          }
          i += 1
          col += 1
        }
        if digits == 0 {
          raise LexError("invalid hex literal", tok_line, tok_col)
        }
        out.push({ kind: IntLit(val), line: tok_line, col: tok_col })
        continue
      }
      let mut val = 0
      let mut is_float = false
      while i < n && (is_digit(src[i]) || src[i] == '_') {
        let dc = src[i]
        if dc != '_' {
          val = val * 10 + (dc.to_int() - '0'.to_int())
        }
        i += 1
        col += 1
      }
      if i + 1 < n && src[i] == '.' && is_digit(src[i + 1]) {
        is_float = true
        i += 1
        col += 1
        while i < n && (is_digit(src[i]) || src[i] == '_') {
          i += 1
          col += 1
        }
      }
      if is_float {
        out.push({ kind: FloatLit(src[start:i].to_owned()), line: tok_line, col: tok_col })
      } else {
        out.push({ kind: IntLit(val), line: tok_line, col: tok_col })
      }
      continue
    }

    // String literals ('...' or "...")
    if c == '"' || c == '\'' {
      let quote = c
      i += 1
      col += 1
      let buf = StringBuilder(capacity=32)
      let mut closed = false
      while i < n {
        let sc = src[i]
        if sc == quote {
          i += 1
          col += 1
          closed = true
          break
        }
        if sc == '\n' {
          raise LexError("unterminated string literal", tok_line, tok_col)
        }
        if sc == '\\' && i + 1 < n {
          i += 1
          col += 1
          let esc = src[i]
          match esc {
            'n' => buf.write_char('\n')
            't' => buf.write_char('\t')
            'r' => buf.write_char('\r')
            '\\' => buf.write_char('\\')
            '"' => buf.write_char('"')
            '\'' => buf.write_char('\'')
            _ => buf.write_char(Int::unsafe_to_char(esc.to_int()))
          }
          i += 1
          col += 1
        } else {
          buf.write_char(Int::unsafe_to_char(sc.to_int()))
          i += 1
          col += 1
        }
      }
      if !closed {
        raise LexError("unterminated string literal", tok_line, tok_col)
      }
      out.push({ kind: StrLit(buf.to_string()), line: tok_line, col: tok_col })
      continue
    }

    // Template literal start: `...` or `...${
    if c == '`' {
      i += 1
      col += 1
      let buf = StringBuilder(capacity=32)
      let mut done = false
      while i < n {
        let tc = src[i]
        if tc == '`' {
          i += 1
          col += 1
          out.push({ kind: TemplateNoSub(buf.to_string()), line: tok_line, col: tok_col })
          done = true
          break
        }
        if tc == '$' && i + 1 < n && src[i + 1] == '{' {
          i += 2
          col += 2
          tpl_brace_stack.push(brace_depth)
          brace_depth += 1
          out.push({ kind: TemplateHead(buf.to_string()), line: tok_line, col: tok_col })
          done = true
          break
        }
        if tc == '\\' && i + 1 < n {
          i += 1
          col += 1
          buf.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        } else {
          if tc == '\n' {
            line += 1
            col = 1
          } else {
            col += 1
          }
          buf.write_char(Int::unsafe_to_char(tc.to_int()))
          i += 1
        }
      }
      if !done {
        raise LexError("unterminated template literal", tok_line, tok_col)
      }
      continue
    }

    // Closing brace: may resume a template literal chunk!
    if c == '}' {
      if tpl_brace_stack.length() > 0 && brace_depth - 1 == tpl_brace_stack[tpl_brace_stack.length() - 1] {
        let _ = tpl_brace_stack.pop()
        brace_depth -= 1
        i += 1
        col += 1
        let buf = StringBuilder(capacity=32)
        let mut done = false
        while i < n {
          let tc = src[i]
          if tc == '`' {
            i += 1
            col += 1
            out.push({ kind: TemplateTail(buf.to_string()), line: tok_line, col: tok_col })
            done = true
            break
          }
          if tc == '$' && i + 1 < n && src[i + 1] == '{' {
            i += 2
            col += 2
            tpl_brace_stack.push(brace_depth)
            brace_depth += 1
            out.push({ kind: TemplateMid(buf.to_string()), line: tok_line, col: tok_col })
            done = true
            break
          }
          if tc == '\\' && i + 1 < n {
            i += 1
            col += 1
            buf.write_char(Int::unsafe_to_char(src[i].to_int()))
            i += 1
            col += 1
          } else {
            if tc == '\n' {
              line += 1
              col = 1
            } else {
              col += 1
            }
            buf.write_char(Int::unsafe_to_char(tc.to_int()))
            i += 1
          }
        }
        if !done {
          raise LexError("unterminated template literal continuation", tok_line, tok_col)
        }
        continue
      }
      brace_depth -= 1
      i += 1
      col += 1
      out.push({ kind: RBrace, line: tok_line, col: tok_col })
      continue
    }

    if c == '{' {
      brace_depth += 1
      i += 1
      col += 1
      out.push({ kind: LBrace, line: tok_line, col: tok_col })
      continue
    }

    // Multi-char and single-char punctuation/operators
    let next : UInt16 = if i + 1 < n { src[i + 1] } else { 0 }
    let next2 : UInt16 = if i + 2 < n { src[i + 2] } else { 0 }

    match c {
      '(' => { out.push({ kind: LParen, line: tok_line, col: tok_col }); i += 1; col += 1 }
      ')' => { out.push({ kind: RParen, line: tok_line, col: tok_col }); i += 1; col += 1 }
      '[' => { out.push({ kind: LBracket, line: tok_line, col: tok_col }); i += 1; col += 1 }
      ']' => { out.push({ kind: RBracket, line: tok_line, col: tok_col }); i += 1; col += 1 }
      ',' => { out.push({ kind: Comma, line: tok_line, col: tok_col }); i += 1; col += 1 }
      ';' => { out.push({ kind: Semi, line: tok_line, col: tok_col }); i += 1; col += 1 }
      ':' => { out.push({ kind: Colon, line: tok_line, col: tok_col }); i += 1; col += 1 }
      '~' => { out.push({ kind: Tilde, line: tok_line, col: tok_col }); i += 1; col += 1 }
      '^' => { out.push({ kind: Caret, line: tok_line, col: tok_col }); i += 1; col += 1 }
      '%' => { out.push({ kind: Percent, line: tok_line, col: tok_col }); i += 1; col += 1 }
      '.' =>
        if next == '.' && next2 == '.' {
          out.push({ kind: Spread, line: tok_line, col: tok_col }); i += 3; col += 3
        } else {
          out.push({ kind: Dot, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '?' =>
        if next == '?' {
          out.push({ kind: Nullish, line: tok_line, col: tok_col }); i += 2; col += 2
        } else if next == '.' {
          out.push({ kind: OptChain, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Question, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '=' =>
        if next == '>' {
          out.push({ kind: Arrow, line: tok_line, col: tok_col }); i += 2; col += 2
        } else if next == '=' && next2 == '=' {
          out.push({ kind: EqEqEq, line: tok_line, col: tok_col }); i += 3; col += 3
        } else if next == '=' {
          out.push({ kind: EqEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Eq, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '!' =>
        if next == '=' && next2 == '=' {
          out.push({ kind: BangEqEq, line: tok_line, col: tok_col }); i += 3; col += 3
        } else if next == '=' {
          out.push({ kind: BangEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Bang, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '+' =>
        if next == '=' {
          out.push({ kind: PlusEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Plus, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '-' =>
        if next == '=' {
          out.push({ kind: MinusEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Minus, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '*' =>
        if next == '*' {
          out.push({ kind: StarStar, line: tok_line, col: tok_col }); i += 2; col += 2
        } else if next == '=' {
          out.push({ kind: StarEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Star, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '/' =>
        if next == '=' {
          out.push({ kind: SlashEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Slash, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '|' =>
        if next == '|' {
          out.push({ kind: PipePipe, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Pipe, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '&' =>
        if next == '&' {
          out.push({ kind: AmpAmp, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Amp, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '<' =>
        if next == '<' {
          out.push({ kind: Shl, line: tok_line, col: tok_col }); i += 2; col += 2
        } else if next == '=' {
          out.push({ kind: LtEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Lt, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      '>' =>
        if next == '>' {
          out.push({ kind: Shr, line: tok_line, col: tok_col }); i += 2; col += 2
        } else if next == '=' {
          out.push({ kind: GtEq, line: tok_line, col: tok_col }); i += 2; col += 2
        } else {
          out.push({ kind: Gt, line: tok_line, col: tok_col }); i += 1; col += 1
        }
      _ => raise LexError("unexpected character", tok_line, tok_col)
    }
  }

  out.push({ kind: Eof, line, col })
  out
}
