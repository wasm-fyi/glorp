///|
pub enum LlTokKind {
  Eof
  LocalId(String)
  GlobalId(String)
  LabelDef(String)
  AttrGroup(String)
  MetadataId(String)
  Ident(String)
  StrLit(String)
  IntLit(Int64)
  FloatLit(String)
  LParen
  RParen
  LBrace
  RBrace
  LBracket
  RBracket
  LAngle
  RAngle
  Eq
  Comma
  Colon
  Star
  Ellipsis
}

///|
pub struct LlTok {
  kind : LlTokKind
  line : Int
}

///|
fn is_ws(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\r'
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ident_char(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '.' ||
  c == '$' ||
  c == '-'
}

///|
pub fn lex_llvm_ir(src : String) -> Array[LlTok] {
  let toks : Array[LlTok] = []
  let n = src.length()
  let mut i = 0
  let mut line = 1

  while i < n {
    let c = src[i]
    if is_ws(c) {
      i += 1
      continue
    }
    if c == '\n' {
      line += 1
      i += 1
      continue
    }
    if c == ';' {
      while i < n && src[i] != '\n' {
        i += 1
      }
      continue
    }

    if c == '(' {
      toks.push({ kind: LParen, line })
      i += 1
      continue
    }
    if c == ')' {
      toks.push({ kind: RParen, line })
      i += 1
      continue
    }
    if c == '{' {
      toks.push({ kind: LBrace, line })
      i += 1
      continue
    }
    if c == '}' {
      toks.push({ kind: RBrace, line })
      i += 1
      continue
    }
    if c == '[' {
      toks.push({ kind: LBracket, line })
      i += 1
      continue
    }
    if c == ']' {
      toks.push({ kind: RBracket, line })
      i += 1
      continue
    }
    if c == '<' {
      toks.push({ kind: LAngle, line })
      i += 1
      continue
    }
    if c == '>' {
      toks.push({ kind: RAngle, line })
      i += 1
      continue
    }
    if c == '=' {
      toks.push({ kind: Eq, line })
      i += 1
      continue
    }
    if c == ',' {
      toks.push({ kind: Comma, line })
      i += 1
      continue
    }
    if c == ':' {
      toks.push({ kind: Colon, line })
      i += 1
      continue
    }
    if c == '*' {
      toks.push({ kind: Star, line })
      i += 1
      continue
    }
    if c == '.' && i + 2 < n && src[i + 1] == '.' && src[i + 2] == '.' {
      toks.push({ kind: Ellipsis, line })
      i += 3
      continue
    }

    if c == '"' {
      i += 1
      let start = i
      while i < n && src[i] != '"' {
        if src[i] == '\\' && i + 1 < n {
          i += 2
        } else {
          i += 1
        }
      }
      let s = src[start:i].to_owned()
      if i < n && src[i] == '"' {
        i += 1
      }
      toks.push({ kind: StrLit(s), line })
      continue
    }

    if c == '%' || c == '@' || c == '#' || c == '!' {
      let sigil = c
      i += 1
      let name = if i < n && src[i] == '"' {
        i += 1
        let start = i
        while i < n && src[i] != '"' {
          i += 1
        }
        let s = src[start:i].to_owned()
        if i < n && src[i] == '"' {
          i += 1
        }
        s
      } else {
        let start = i
        while i < n && is_ident_char(src[i]) {
          i += 1
        }
        src[start:i].to_owned()
      }
      match sigil {
        '%' => toks.push({ kind: LocalId(name), line })
        '@' => toks.push({ kind: GlobalId(name), line })
        '#' => toks.push({ kind: AttrGroup(name), line })
        _ => toks.push({ kind: MetadataId(name), line })
      }
      continue
    }

    // Signed/unsigned integer or float literal
    if is_digit(c) || (c == '-' && i + 1 < n && is_digit(src[i + 1])) {
      let start = i
      let mut neg = false
      if c == '-' {
        neg = true
        i += 1
      }
      if i + 1 < n && src[i] == '0' && (src[i + 1] == 'x' || src[i + 1] == 'X') {
        i += 2
        let mut hv : Int64 = 0L
        while i < n &&
              ((src[i] >= '0' && src[i] <= '9') ||
              (src[i] >= 'a' && src[i] <= 'f') ||
              (src[i] >= 'A' && src[i] <= 'F')) {
          let hc = src[i]
          let d = if hc >= '0' && hc <= '9' {
            hc.to_int() - '0'.to_int()
          } else if hc >= 'a' && hc <= 'f' {
            hc.to_int() - 'a'.to_int() + 10
          } else {
            hc.to_int() - 'A'.to_int() + 10
          }
          hv = (hv << 4) | d.to_int64()
          i += 1
        }
        toks.push({ kind: IntLit(if neg { -hv } else { hv }), line })
        continue
      }
      let mut iv : Int64 = 0L
      while i < n && is_digit(src[i]) {
        iv = iv * 10L + (src[i].to_int() - '0'.to_int()).to_int64()
        i += 1
      }
      if i < n &&
         (src[i] == '.' || src[i] == 'e' || src[i] == 'E') {
        while i < n &&
              (is_digit(src[i]) ||
              src[i] == '.' ||
              src[i] == 'e' ||
              src[i] == 'E' ||
              src[i] == '+' ||
              src[i] == '-') {
          i += 1
        }
        toks.push({ kind: FloatLit(src[start:i].to_owned()), line })
      } else {
        toks.push({ kind: IntLit(if neg { -iv } else { iv }), line })
      }
      continue
    }

    if is_ident_char(c) {
      let start = i
      while i < n && is_ident_char(src[i]) {
        i += 1
      }
      let word = src[start:i].to_owned()
      // Check for basic block label: `label:`
      if i < n && src[i] == ':' {
        i += 1
        toks.push({ kind: LabelDef(word), line })
      } else {
        toks.push({ kind: Ident(word), line })
      }
      continue
    }

    i += 1
  }
  toks.push({ kind: Eof, line })
  toks
}
