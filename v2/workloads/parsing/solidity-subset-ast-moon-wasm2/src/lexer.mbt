///|
pub enum SolTokKind {
  Eof
  Ident(String)
  NumLit(String)
  StrLit(String)
  HexStrLit(String)
  // Keywords
  KwPragma
  KwImport
  KwContract
  KwInterface
  KwLibrary
  KwAbstract
  KwIs
  KwUsing
  KwFor
  KwStruct
  KwEnum
  KwEvent
  KwError
  KwModifier
  KwFunction
  KwConstructor
  KwReceive
  KwFallback
  KwMapping
  KwMemory
  KwStorage
  KwCalldata
  KwPublic
  KwExternal
  KwInternal
  KwPrivate
  KwPure
  KwView
  KwPayable
  KwConstant
  KwImmutable
  KwOverride
  KwVirtual
  KwIndexed
  KwAnonymous
  KwReturns
  KwReturn
  KwIf
  KwElse
  KwWhile
  KwBreak
  KwContinue
  KwUnchecked
  KwAssembly
  KwTry
  KwCatch
  KwEmit
  KwRevert
  KwNew
  KwType
  KwTrue
  KwFalse
  // Yul-specific contextual keywords (lexed as Ident or Kw)
  KwLet
  KwSwitch
  KwCase
  KwDefault
  KwLeave
  // Punctuation & Operators
  LParen
  RParen
  LBrace
  RBrace
  LBracket
  RBracket
  Semi
  Colon
  ColonEq // :=
  Comma
  Dot
  Arrow // =>
  Question
  Eq
  EqEq
  BangEq
  Lt
  LtEq
  Gt
  GtEq
  Shl
  Shr
  Plus
  Minus
  PlusPlus
  MinusMinus
  Star
  StarStar
  Slash
  Percent
  PlusEq
  MinusEq
  StarEq
  SlashEq
  Amp
  AmpAmp
  Pipe
  PipePipe
  Caret
  Tilde
  Bang
}

///|
pub struct SolTok {
  kind : SolTokKind
  line : Int
  col : Int
}

///|
fn is_id_start(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$'
}

///|
fn is_id_cont(c : UInt16) -> Bool {
  is_id_start(c) || (c >= '0' && c <= '9')
}

///|
fn is_dec_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_hex_digit(c : UInt16) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn sol_kw(s : String) -> SolTokKind {
  match s {
    "pragma" => KwPragma
    "import" => KwImport
    "contract" => KwContract
    "interface" => KwInterface
    "library" => KwLibrary
    "abstract" => KwAbstract
    "is" => KwIs
    "using" => KwUsing
    "for" => KwFor
    "struct" => KwStruct
    "enum" => KwEnum
    "event" => KwEvent
    "error" => KwError
    "modifier" => KwModifier
    "function" => KwFunction
    "constructor" => KwConstructor
    "receive" => KwReceive
    "fallback" => KwFallback
    "mapping" => KwMapping
    "memory" => KwMemory
    "storage" => KwStorage
    "calldata" => KwCalldata
    "public" => KwPublic
    "external" => KwExternal
    "internal" => KwInternal
    "private" => KwPrivate
    "pure" => KwPure
    "view" => KwView
    "payable" => KwPayable
    "constant" => KwConstant
    "immutable" => KwImmutable
    "override" => KwOverride
    "virtual" => KwVirtual
    "indexed" => KwIndexed
    "anonymous" => KwAnonymous
    "returns" => KwReturns
    "return" => KwReturn
    "if" => KwIf
    "else" => KwElse
    "while" => KwWhile
    "break" => KwBreak
    "continue" => KwContinue
    "unchecked" => KwUnchecked
    "assembly" => KwAssembly
    "try" => KwTry
    "catch" => KwCatch
    "emit" => KwEmit
    "revert" => KwRevert
    "new" => KwNew
    "type" => KwType
    "true" => KwTrue
    "false" => KwFalse
    "let" => KwLet
    "switch" => KwSwitch
    "case" => KwCase
    "default" => KwDefault
    "leave" => KwLeave
    _ => Ident(s)
  }
}

///|
pub fn lex_solidity(src : String) -> Array[SolTok] raise SolidityError {
  let out : Array[SolTok] = []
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
      let sl = line
      let sc = col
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
        raise SolLexError("unterminated block comment", sl, sc)
      }
      continue
    }

    let tl = line
    let tc = col

    // hex"..."
    if c == 'h' &&
      i + 3 < n &&
      src[i + 1] == 'e' &&
      src[i + 2] == 'x' &&
      (src[i + 3] == '"' || src[i + 3] == '\'') {
      let q = src[i + 3]
      i += 4
      col += 4
      let sb = StringBuilder(capacity=32)
      while i < n && src[i] != q {
        if !is_hex_digit(src[i]) && src[i] != '_' {
          raise SolLexError("invalid hex literal digit", tl, tc)
        }
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      if i >= n {
        raise SolLexError("unterminated hex literal", tl, tc)
      }
      i += 1
      col += 1
      out.push({ kind: HexStrLit(sb.to_string()), line: tl, col: tc })
      continue
    }

    if is_id_start(c) {
      let sb = StringBuilder(capacity=20)
      while i < n && is_id_cont(src[i]) {
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: sol_kw(sb.to_string()), line: tl, col: tc })
      continue
    }

    if is_dec_digit(c) {
      let sb = StringBuilder(capacity=20)
      if c == '0' && i + 1 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') {
        sb.write_string("0x")
        i += 2
        col += 2
        if i >= n || !is_hex_digit(src[i]) {
          raise SolLexError("empty hex number", tl, tc)
        }
        while i < n && (is_hex_digit(src[i]) || src[i] == '_') {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
      } else {
        while i < n && (is_dec_digit(src[i]) || src[i] == '_') {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        if i < n && (src[i] == 'e' || src[i] == 'E') {
          sb.write_char('e')
          i += 1
          col += 1
          if i < n && (src[i] == '+' || src[i] == '-') {
            sb.write_char(Int::unsafe_to_char(src[i].to_int()))
            i += 1
            col += 1
          }
          while i < n && is_dec_digit(src[i]) {
            sb.write_char(Int::unsafe_to_char(src[i].to_int()))
            i += 1
            col += 1
          }
        }
      }
      out.push({ kind: NumLit(sb.to_string()), line: tl, col: tc })
      continue
    }

    if c == '"' || c == '\'' {
      let q = c
      i += 1
      col += 1
      let sb = StringBuilder(capacity=32)
      let mut closed = false
      while i < n {
        if src[i] == q {
          i += 1
          col += 1
          closed = true
          break
        }
        if src[i] == '\\' && i + 1 < n {
          i += 1
          col += 1
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        } else {
          if src[i] == '\n' {
            raise SolLexError("newline in string literal", tl, tc)
          }
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
      }
      if !closed {
        raise SolLexError("unterminated string literal", tl, tc)
      }
      out.push({ kind: StrLit(sb.to_string()), line: tl, col: tc })
      continue
    }

    // Multi-char operators
    if i + 1 < n {
      let c2 = src[i + 1]
      let two : SolTokKind? = match (c, c2) {
        (':', '=') => Some(ColonEq)
        ('=', '>') => Some(Arrow)
        ('=', '=') => Some(EqEq)
        ('!', '=') => Some(BangEq)
        ('<', '=') => Some(LtEq)
        ('>', '=') => Some(GtEq)
        ('<', '<') => Some(Shl)
        ('>', '>') => Some(Shr)
        ('+', '+') => Some(PlusPlus)
        ('-', '-') => Some(MinusMinus)
        ('*', '*') => Some(StarStar)
        ('+', '=') => Some(PlusEq)
        ('-', '=') => Some(MinusEq)
        ('*', '=') => Some(StarEq)
        ('/', '=') => Some(SlashEq)
        ('&', '&') => Some(AmpAmp)
        ('|', '|') => Some(PipePipe)
        _ => None
      }
      match two {
        Some(k) => {
          out.push({ kind: k, line: tl, col: tc })
          i += 2
          col += 2
          continue
        }
        None => ()
      }
    }

    let kind = match c {
      '(' => LParen
      ')' => RParen
      '{' => LBrace
      '}' => RBrace
      '[' => LBracket
      ']' => RBracket
      ';' => Semi
      ':' => Colon
      ',' => Comma
      '.' => Dot
      '?' => Question
      '=' => Eq
      '<' => Lt
      '>' => Gt
      '+' => Plus
      '-' => Minus
      '*' => Star
      '/' => Slash
      '%' => Percent
      '&' => Amp
      '|' => Pipe
      '^' => Caret
      '~' => Tilde
      '!' => Bang
      _ => raise SolLexError("unexpected character", tl, tc)
    }
    out.push({ kind, line: tl, col: tc })
    i += 1
    col += 1
  }

  out.push({ kind: Eof, line, col })
  out
}
