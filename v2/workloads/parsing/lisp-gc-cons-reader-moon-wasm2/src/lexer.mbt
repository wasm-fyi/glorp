///|
pub enum LispTokKind {
  LParen
  RParen
  LBracket
  RBracket
  HashParen
  HashU8Paren
  Dot
  Quote
  Quasiquote
  Unquote
  UnquoteSplicing
  SymTok(String)
  StrTok(String)
  IntTok(Int64)
  FloatTok(Double)
  BoolTok(Bool)
  CharTok(Int)
}

///|
pub struct LispTok {
  kind : LispTokKind
  pos : Int
}

///|
fn is_ws(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_delim(c : UInt16) -> Bool {
  is_ws(c) ||
  c == '(' ||
  c == ')' ||
  c == '[' ||
  c == ']' ||
  c == '"' ||
  c == '\'' ||
  c == '`' ||
  c == ',' ||
  c == ';'
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn try_parse_number(s : String) -> LispTokKind? {
  let n = s.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  if s[0] == '-' || s[0] == '+' {
    neg = s[0] == '-'
    i = 1
  }
  if i >= n {
    return None
  }
  let mut int_part : Int64 = 0L
  let mut has_digits = false
  while i < n && is_digit(s[i]) {
    has_digits = true
    int_part = int_part * 10L + (s[i].to_int() - '0'.to_int()).to_int64()
    i += 1
  }
  if i == n && has_digits {
    return Some(IntTok(if neg { -int_part } else { int_part }))
  }
  if i < n && s[i] == '.' {
    i += 1
    let mut frac = 0.0
    let mut scale = 0.1
    let mut frac_digits = false
    while i < n && is_digit(s[i]) {
      frac_digits = true
      frac += (s[i].to_int() - '0'.to_int()).to_double() * scale
      scale *= 0.1
      i += 1
    }
    if i == n && (has_digits || frac_digits) {
      let val = int_part.to_double() + frac
      return Some(FloatTok(if neg { -val } else { val }))
    }
  }
  None
}

///|
pub fn lex_sexpr(src : String) -> Array[LispTok] {
  let toks : Array[LispTok] = []
  let n = src.length()
  let mut i = 0

  while i < n {
    let c = src[i]
    if is_ws(c) {
      i += 1
      continue
    }
    // Line comment
    if c == ';' {
      while i < n && src[i] != '\n' {
        i += 1
      }
      continue
    }
    // Nested block comment #| ... |#
    if c == '#' && i + 1 < n && src[i + 1] == '|' {
      i += 2
      let mut depth = 1
      while i + 1 < n && depth > 0 {
        if src[i] == '#' && src[i + 1] == '|' {
          depth += 1
          i += 2
        } else if src[i] == '|' && src[i + 1] == '#' {
          depth -= 1
          i += 2
        } else {
          i += 1
        }
      }
      continue
    }

    let pos = i
    if c == '(' {
      toks.push({ kind: LParen, pos })
      i += 1
      continue
    }
    if c == ')' {
      toks.push({ kind: RParen, pos })
      i += 1
      continue
    }
    if c == '[' {
      toks.push({ kind: LBracket, pos })
      i += 1
      continue
    }
    if c == ']' {
      toks.push({ kind: RBracket, pos })
      i += 1
      continue
    }
    if c == '\'' {
      toks.push({ kind: Quote, pos })
      i += 1
      continue
    }
    if c == '`' {
      toks.push({ kind: Quasiquote, pos })
      i += 1
      continue
    }
    if c == ',' {
      if i + 1 < n && src[i + 1] == '@' {
        toks.push({ kind: UnquoteSplicing, pos })
        i += 2
      } else {
        toks.push({ kind: Unquote, pos })
        i += 1
      }
      continue
    }
    if c == '"' {
      i += 1
      let buf = StringBuilder()
      while i < n && src[i] != '"' {
        if src[i] == '\\' && i + 1 < n {
          i += 1
          let esc = src[i]
          match esc {
            'n' => buf.write_char('\n')
            't' => buf.write_char('\t')
            'r' => buf.write_char('\r')
            '"' => buf.write_char('"')
            '\\' => buf.write_char('\\')
            _ => buf.write_char(Int::unsafe_to_char(esc.to_int()))
          }
          i += 1
        } else {
          buf.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
        }
      }
      if i < n && src[i] == '"' {
        i += 1
      }
      toks.push({ kind: StrTok(buf.to_string()), pos })
      continue
    }
    if c == '#' {
      if i + 1 < n && src[i + 1] == '(' {
        toks.push({ kind: HashParen, pos })
        i += 2
        continue
      }
      if i + 3 < n && src[i + 1] == 'u' && src[i + 2] == '8' && src[i + 3] == '(' {
        toks.push({ kind: HashU8Paren, pos })
        i += 4
        continue
      }
      if i + 1 < n && src[i + 1] == '\\' {
        i += 2
        let start = i
        while i < n && !is_delim(src[i]) {
          i += 1
        }
        let cname = src[start:i].to_owned()
        let code = match cname {
          "space" => 32
          "newline" => 10
          "tab" => 9
          _ => if cname.length() > 0 { cname[0].to_int() } else { 0 }
        }
        toks.push({ kind: CharTok(code), pos })
        continue
      }
      if i + 1 < n && (src[i + 1] == 't' || src[i + 1] == 'f') {
        let bv = src[i + 1] == 't'
        i += 2
        while i < n && !is_delim(src[i]) {
          i += 1
        }
        toks.push({ kind: BoolTok(bv), pos })
        continue
      }
      if i + 1 < n && src[i + 1] == 'x' {
        i += 2
        let mut hv : Int64 = 0L
        while i < n && !is_delim(src[i]) {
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
        toks.push({ kind: IntTok(hv), pos })
        continue
      }
    }

    // Atom: dot, number, or symbol
    let start = i
    while i < n && !is_delim(src[i]) {
      i += 1
    }
    let atom = src[start:i].to_owned()
    if atom == "." {
      toks.push({ kind: Dot, pos })
    } else {
      match try_parse_number(atom) {
        Some(num_tok) => toks.push({ kind: num_tok, pos })
        None => toks.push({ kind: SymTok(atom), pos })
      }
    }
  }
  toks
}
