// Complete jq-subset lexer including string interpolation, keywords, $variables, and operators

priv enum JqTokKind {
  TDot        // .
  TDotDot     // ..
  TPipe       // |
  TComma      // ,
  TSemi       // ;
  TColon      // :
  TQuestion   // ?
  TAlt        // //
  TEq         // ==
  TNe         // !=
  TLt         // <
  TLe         // <=
  TGt         // >
  TGe         // >=
  TPlus       // +
  TMinus      // -
  TStar       // *
  TSlash      // /
  TPercent    // %
  TLParen     // (
  TRParen     // )
  TLBracket   // [
  TRBracket   // ]
  TLBrace     // {
  TRBrace     // }
  TNull
  TBool(Bool)
  TNum(Double)
  TStr(String)
  TStrInterp(Array[InterpPart])
  TIdent(String)
  TVar(String)
  // Keywords
  KAnd
  KOr
  KNot
  KIf
  KThen
  KElif
  KElse
  KEnd
  KTry
  KCatch
  KAs
  KDef
  KReduce
  KForeach
  TEof
}

priv enum InterpPart {
  LitPart(String)
  ExprPart(String) // raw jq expression inside \(...)
}

priv struct JqTok {
  kind : JqTokKind
  pos : Int
}

priv struct JqLexer {
  src : String
  len : Int
  mut pos : Int
}

fn JqLexer::new(src : String) -> JqLexer {
  { src, len: src.length(), pos: 0 }
}

fn JqLexer::peek(self : JqLexer) -> Int {
  if self.pos < self.len {
    self.src.code_unit_at(self.pos).to_int()
  } else {
    -1
  }
}

fn JqLexer::peek_at(self : JqLexer, off : Int) -> Int {
  let i = self.pos + off
  if i >= 0 && i < self.len {
    self.src.code_unit_at(i).to_int()
  } else {
    -1
  }
}

fn JqLexer::adv(self : JqLexer) -> Int {
  let c = self.peek()
  if self.pos < self.len {
    self.pos = self.pos + 1
  }
  c
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_id_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_id_part(c : Int) -> Bool {
  is_id_start(c) || is_digit(c)
}

fn JqLexer::skip_ws(self : JqLexer) -> Unit {
  while self.pos < self.len {
    let c = self.peek()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      self.pos = self.pos + 1
    } else if c == 35 {
      // # comment
      while self.pos < self.len && self.peek() != 10 {
        self.pos = self.pos + 1
      }
    } else {
      break
    }
  }
}

fn JqLexer::read_string_or_interp(self : JqLexer) -> JqTokKind raise JqError {
  let start = self.pos
  let parts : Array[InterpPart] = []
  let mut has_interp = false
  let mut sb = StringBuilder(capacity=32)

  while self.pos < self.len {
    let c = self.adv()
    if c == 34 {
      // closing "
      if !has_interp {
        return TStr(sb.to_string())
      }
      let tail = sb.to_string()
      if tail.length() > 0 {
        parts.push(LitPart(tail))
      }
      return TStrInterp(parts)
    }
    if c == 92 {
      if self.pos >= self.len {
        raise ParseErr(start, "unterminated escape")
      }
      let esc = self.adv()
      if esc == 40 {
        // \(expr) interpolation!
        has_interp = true
        let cur = sb.to_string()
        if cur.length() > 0 {
          parts.push(LitPart(cur))
        }
        sb = StringBuilder(capacity=16)
        let expr_sb = StringBuilder(capacity=24)
        let mut depth = 1
        while self.pos < self.len && depth > 0 {
          let ec = self.adv()
          if ec == 40 {
            depth = depth + 1
            expr_sb.write_char('(')
          } else if ec == 41 {
            depth = depth - 1
            if depth > 0 {
              expr_sb.write_char(')')
            }
          } else {
            expr_sb.write_char(Int::unsafe_to_char(ec))
          }
        }
        if depth != 0 {
          raise ParseErr(self.pos, "unterminated string interpolation")
        }
        parts.push(ExprPart(expr_sb.to_string()))
      } else {
        match esc {
          110 => sb.write_char('\n')
          114 => sb.write_char('\r')
          116 => sb.write_char('\t')
          92 => sb.write_char('\\')
          34 => sb.write_char('"')
          47 => sb.write_char('/')
          _ => sb.write_char(Int::unsafe_to_char(esc))
        }
      }
    } else {
      sb.write_char(Int::unsafe_to_char(c))
    }
  }
  raise ParseErr(start, "unterminated string")
}

fn JqLexer::read_num(self : JqLexer) -> Double {
  let mut int_part = 0.0
  while is_digit(self.peek()) {
    int_part = int_part * 10.0 + (self.adv() - 48).to_double()
  }
  let mut frac = 0.0
  let mut scale = 0.1
  if self.peek() == 46 && is_digit(self.peek_at(1)) {
    let _ = self.adv()
    while is_digit(self.peek()) {
      frac = frac + (self.adv() - 48).to_double() * scale
      scale = scale * 0.1
    }
  }
  let mut res = int_part + frac
  if self.peek() == 101 || self.peek() == 69 {
    let _ = self.adv()
    let mut neg = false
    if self.peek() == 45 {
      neg = true
      let _ = self.adv()
    } else if self.peek() == 43 {
      let _ = self.adv()
    }
    let mut exp = 0
    while is_digit(self.peek()) {
      exp = exp * 10 + (self.adv() - 48)
    }
    let mut p = 1.0
    for _i = 0; _i < exp; _i = _i + 1 {
      p = p * 10.0
    }
    res = if neg { res / p } else { res * p }
  }
  res
}

fn JqLexer::tokenize(self : JqLexer) -> Array[JqTok] raise JqError {
  let out : Array[JqTok] = []
  while true {
    self.skip_ws()
    let pos = self.pos
    if self.pos >= self.len {
      out.push({ kind: TEof, pos })
      break
    }
    let c = self.peek()
    if c == 34 {
      let _ = self.adv()
      out.push({ kind: self.read_string_or_interp(), pos })
      continue
    }
    if is_digit(c) {
      out.push({ kind: TNum(self.read_num()), pos })
      continue
    }
    if c == 36 {
      // $var
      let _ = self.adv()
      let sb = StringBuilder(capacity=12)
      while is_id_part(self.peek()) {
        sb.write_char(Int::unsafe_to_char(self.adv()))
      }
      out.push({ kind: TVar(sb.to_string()), pos })
      continue
    }
    if is_id_start(c) {
      let sb = StringBuilder(capacity=16)
      while is_id_part(self.peek()) {
        sb.write_char(Int::unsafe_to_char(self.adv()))
      }
      let s = sb.to_string()
      let kind = match s {
        "null" => TNull
        "true" => TBool(true)
        "false" => TBool(false)
        "and" => KAnd
        "or" => KOr
        "not" => KNot
        "if" => KIf
        "then" => KThen
        "elif" => KElif
        "else" => KElse
        "end" => KEnd
        "try" => KTry
        "catch" => KCatch
        "as" => KAs
        "def" => KDef
        "reduce" => KReduce
        "foreach" => KForeach
        _ => TIdent(s)
      }
      out.push({ kind, pos })
      continue
    }

    let _ = self.adv()
    match c {
      46 =>
        if self.peek() == 46 {
          let _ = self.adv()
          out.push({ kind: TDotDot, pos })
        } else {
          out.push({ kind: TDot, pos })
        }
      124 => out.push({ kind: TPipe, pos })
      44 => out.push({ kind: TComma, pos })
      59 => out.push({ kind: TSemi, pos })
      58 => out.push({ kind: TColon, pos })
      63 => out.push({ kind: TQuestion, pos })
      47 =>
        if self.peek() == 47 {
          let _ = self.adv()
          out.push({ kind: TAlt, pos })
        } else {
          out.push({ kind: TSlash, pos })
        }
      61 =>
        if self.peek() == 61 {
          let _ = self.adv()
          out.push({ kind: TEq, pos })
        } else {
          raise ParseErr(pos, "expected '=='")
        }
      33 =>
        if self.peek() == 61 {
          let _ = self.adv()
          out.push({ kind: TNe, pos })
        } else {
          raise ParseErr(pos, "expected '!='")
        }
      60 =>
        if self.peek() == 61 {
          let _ = self.adv()
          out.push({ kind: TLe, pos })
        } else {
          out.push({ kind: TLt, pos })
        }
      62 =>
        if self.peek() == 61 {
          let _ = self.adv()
          out.push({ kind: TGe, pos })
        } else {
          out.push({ kind: TGt, pos })
        }
      43 => out.push({ kind: TPlus, pos })
      45 => out.push({ kind: TMinus, pos })
      42 => out.push({ kind: TStar, pos })
      37 => out.push({ kind: TPercent, pos })
      40 => out.push({ kind: TLParen, pos })
      41 => out.push({ kind: TRParen, pos })
      91 => out.push({ kind: TLBracket, pos })
      93 => out.push({ kind: TRBracket, pos })
      123 => out.push({ kind: TLBrace, pos })
      125 => out.push({ kind: TRBrace, pos })
      _ => raise ParseErr(pos, "unexpected char")
    }
  }
  out
}
