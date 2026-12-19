// ============================================================================
// OpenCypher-Subset Lexer & Recursive-Descent Parser
// ============================================================================

priv enum TokKind {
  TIdent(String)
  TStr(String)
  TInt(Int64)
  TLParen
  TRParen
  TLBrack
  TRBrack
  TColon
  TComma
  TDot
  TDotDot
  TDash
  TLArrow // <-
  TRArrow // ->
  TStar
  TEq
  TNeq // <>
  TLt
  TLe
  TGt
  TGe
  TEof
}

fn is_alpha(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn ascii_upper(s : String) -> String {
  let mut out = ""
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c >= 97 && c <= 122 {
      out = out + Int::unsafe_to_char(c - 32).to_string()
    } else {
      out = out + Int::unsafe_to_char(c).to_string()
    }
  }
  out
}

fn substr(s : String, start : Int, end_idx : Int) -> String {
  let mut out = ""
  for i = start; i < end_idx; i = i + 1 {
    out = out + Int::unsafe_to_char(s[i].to_int()).to_string()
  }
  out
}

fn tokenize_cypher(src : String) -> Array[TokKind] {
  let toks : Array[TokKind] = []
  let n = src.length()
  let mut i = 0
  while i < n {
    let c = src[i].to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      i = i + 1
      continue
    }
    if c == 40 { toks.push(TLParen); i = i + 1; continue }
    if c == 41 { toks.push(TRParen); i = i + 1; continue }
    if c == 91 { toks.push(TLBrack); i = i + 1; continue }
    if c == 93 { toks.push(TRBrack); i = i + 1; continue }
    if c == 58 { toks.push(TColon); i = i + 1; continue }
    if c == 44 { toks.push(TComma); i = i + 1; continue }
    if c == 42 { toks.push(TStar); i = i + 1; continue }
    if c == 61 { toks.push(TEq); i = i + 1; continue }
    if c == 46 {
      if i + 1 < n && src[i + 1].to_int() == 46 {
        toks.push(TDotDot)
        i = i + 2
      } else {
        toks.push(TDot)
        i = i + 1
      }
      continue
    }
    if c == 45 {
      if i + 1 < n && src[i + 1].to_int() == 62 {
        toks.push(TRArrow)
        i = i + 2
      } else {
        toks.push(TDash)
        i = i + 1
      }
      continue
    }
    if c == 60 {
      if i + 1 < n && src[i + 1].to_int() == 45 {
        toks.push(TLArrow); i = i + 2
      } else if i + 1 < n && src[i + 1].to_int() == 62 {
        toks.push(TNeq); i = i + 2
      } else if i + 1 < n && src[i + 1].to_int() == 61 {
        toks.push(TLe); i = i + 2
      } else {
        toks.push(TLt); i = i + 1
      }
      continue
    }
    if c == 62 {
      if i + 1 < n && src[i + 1].to_int() == 61 {
        toks.push(TGe); i = i + 2
      } else {
        toks.push(TGt); i = i + 1
      }
      continue
    }
    if c == 39 {
      i = i + 1
      let s0 = i
      while i < n && src[i].to_int() != 39 {
        i = i + 1
      }
      toks.push(TStr(substr(src, s0, i)))
      if i < n { i = i + 1 }
      continue
    }
    if is_digit(c) {
      let mut val = 0L
      while i < n && is_digit(src[i].to_int()) {
        val = val * 10L + (src[i].to_int() - 48).to_int64()
        i = i + 1
      }
      toks.push(TInt(val))
      continue
    }
    if is_alpha(c) {
      let s0 = i
      while i < n && (is_alpha(src[i].to_int()) || is_digit(src[i].to_int())) {
        i = i + 1
      }
      toks.push(TIdent(substr(src, s0, i)))
      continue
    }
    i = i + 1
  }
  toks.push(TEof)
  toks
}

priv struct Parser {
  toks : Array[TokKind]
  mut pos : Int
}

fn Parser::peek(self : Parser) -> TokKind {
  self.toks[self.pos]
}

fn Parser::adv(self : Parser) -> TokKind {
  let t = self.toks[self.pos]
  if self.pos + 1 < self.toks.length() {
    self.pos = self.pos + 1
  }
  t
}

fn Parser::is_kw(self : Parser, kw : String) -> Bool {
  match self.peek() {
    TIdent(s) => ascii_upper(s) == kw
    _ => false
  }
}

fn Parser::eat_kw(self : Parser, kw : String) -> Bool {
  if self.is_kw(kw) {
    ignore(self.adv())
    true
  } else {
    false
  }
}

fn Parser::expect_ident(self : Parser) -> String {
  match self.adv() {
    TIdent(s) => s
    _ => ""
  }
}

fn Parser::parse_node_pat(self : Parser) -> NodePat {
  ignore(self.adv()) // (
  let mut var_name = ""
  let mut label = ""
  match self.peek() {
    TIdent(v) => {
      var_name = v
      ignore(self.adv())
    }
    _ => ()
  }
  match self.peek() {
    TColon => {
      ignore(self.adv())
      label = self.expect_ident()
    }
    _ => ()
  }
  match self.peek() {
    TRParen => ignore(self.adv())
    _ => ()
  }
  { var_name, label }
}

fn Parser::parse_rel_pat(self : Parser) -> RelPat {
  let mut left_arrow = false
  match self.peek() {
    TLArrow => { left_arrow = true; ignore(self.adv()) }
    TDash => ignore(self.adv())
    _ => ()
  }
  let mut var_name = ""
  let mut rel_type = "*"
  let mut min_hops = 1
  let mut max_hops = 1
  match self.peek() {
    TLBrack => {
      ignore(self.adv())
      match self.peek() {
        TIdent(v) => { var_name = v; ignore(self.adv()) }
        _ => ()
      }
      match self.peek() {
        TColon => {
          ignore(self.adv())
          rel_type = self.expect_ident()
        }
        _ => ()
      }
      match self.peek() {
        TStar => {
          ignore(self.adv())
          match self.peek() {
            TInt(lo) => {
              min_hops = lo.to_int()
              ignore(self.adv())
              match self.peek() {
                TDotDot => {
                  ignore(self.adv())
                  match self.peek() {
                    TInt(hi) => { max_hops = hi.to_int(); ignore(self.adv()) }
                    _ => max_hops = 4
                  }
                }
                _ => max_hops = min_hops
              }
            }
            _ => { min_hops = 1; max_hops = 3 }
          }
        }
        _ => ()
      }
      match self.peek() {
        TRBrack => ignore(self.adv())
        _ => ()
      }
    }
    _ => ()
  }
  let mut right_arrow = false
  match self.peek() {
    TRArrow => { right_arrow = true; ignore(self.adv()) }
    TDash => ignore(self.adv())
    _ => ()
  }
  let dir = if left_arrow && !right_arrow {
    In
  } else if !left_arrow && right_arrow {
    Out
  } else {
    Undir
  }
  { var_name, rel_type, dir, min_hops, max_hops }
}

fn Parser::parse_atom(self : Parser) -> Expr {
  match self.peek() {
    TLParen => {
      ignore(self.adv())
      let e = self.parse_or()
      match self.peek() {
        TRParen => ignore(self.adv())
        _ => ()
      }
      e
    }
    TInt(x) => { ignore(self.adv()); ELit(PInt(x)) }
    TStr(s) => { ignore(self.adv()); ELit(PStr(s)) }
    TIdent(s) => {
      let up = ascii_upper(s)
      if up == "TRUE" {
        ignore(self.adv()); return ELit(PBool(true))
      }
      if up == "FALSE" {
        ignore(self.adv()); return ELit(PBool(false))
      }
      if up == "NULL" {
        ignore(self.adv()); return ELit(PNull)
      }
      ignore(self.adv())
      match self.peek() {
        TDot => {
          ignore(self.adv())
          let prop = self.expect_ident()
          EProp(s, prop)
        }
        TLParen => {
          // id(var)
          ignore(self.adv())
          let v = self.expect_ident()
          match self.peek() { TRParen => ignore(self.adv()); _ => () }
          EId(v)
        }
        _ => EProp(s, "")
      }
    }
    _ => { ignore(self.adv()); ELit(PNull) }
  }
}

fn Parser::parse_cmp(self : Parser) -> Expr {
  if self.eat_kw("NOT") {
    return ENot(self.parse_cmp())
  }
  let lhs = self.parse_atom()
  let op = match self.peek() {
    TEq => "="
    TNeq => "<>"
    TLt => "<"
    TLe => "<="
    TGt => ">"
    TGe => ">="
    _ => return lhs
  }
  ignore(self.adv())
  let rhs = self.parse_atom()
  ECmp(op, lhs, rhs)
}

fn Parser::parse_and(self : Parser) -> Expr {
  let mut e = self.parse_cmp()
  while self.eat_kw("AND") {
    e = EAnd(e, self.parse_cmp())
  }
  e
}

fn Parser::parse_or(self : Parser) -> Expr {
  let mut e = self.parse_and()
  while self.eat_kw("OR") {
    e = EOr(e, self.parse_and())
  }
  e
}

fn parse_cypher(src : String) -> CypherQuery {
  let p : Parser = { toks: tokenize_cypher(src), pos: 0 }
  let patterns : Array[PatternChain] = []
  if p.eat_kw("MATCH") {
    while true {
      let start = p.parse_node_pat()
      let steps : Array[(RelPat, NodePat)] = []
      while true {
        match p.peek() {
          TDash | TLArrow => {
            let rp = p.parse_rel_pat()
            let np = p.parse_node_pat()
            steps.push((rp, np))
          }
          _ => break
        }
      }
      patterns.push({ start, steps })
      match p.peek() {
        TComma => ignore(p.adv())
        _ => break
      }
    }
  }
  let where_expr : Expr? = if p.eat_kw("WHERE") { Some(p.parse_or()) } else { None }
  let returns : Array[ReturnItem] = []
  if p.eat_kw("RETURN") {
    while true {
      match p.peek() {
        TIdent(id) => {
          let up = ascii_upper(id)
          ignore(p.adv())
          if up == "COUNT" {
            match p.peek() { TLParen => ignore(p.adv()); _ => () }
            match p.peek() {
              TStar => {
                ignore(p.adv())
                match p.peek() { TRParen => ignore(p.adv()); _ => () }
                returns.push(RCountStar("count_star"))
              }
              TIdent(v) => {
                ignore(p.adv())
                match p.peek() { TRParen => ignore(p.adv()); _ => () }
                returns.push(RCountVar(v, "count_" + v))
              }
              _ => ()
            }
          } else if up == "SUM" {
            match p.peek() { TLParen => ignore(p.adv()); _ => () }
            let v = p.expect_ident()
            let mut prop = ""
            match p.peek() {
              TDot => { ignore(p.adv()); prop = p.expect_ident() }
              _ => ()
            }
            match p.peek() { TRParen => ignore(p.adv()); _ => () }
            returns.push(RSumProp(v, prop, "sum_" + v + "_" + prop))
          } else {
            let mut prop = ""
            match p.peek() {
              TDot => { ignore(p.adv()); prop = p.expect_ident() }
              _ => ()
            }
            returns.push(RProp(id, prop, id + "." + prop))
          }
        }
        _ => break
      }
      match p.peek() {
        TComma => ignore(p.adv())
        _ => break
      }
    }
  }
  let order_by : OrderItem? = if p.eat_kw("ORDER") {
    ignore(p.eat_kw("BY"))
    let v = p.expect_ident()
    let mut prop = ""
    match p.peek() {
      TDot => { ignore(p.adv()); prop = p.expect_ident() }
      _ => ()
    }
    let desc = if p.eat_kw("DESC") { true } else { ignore(p.eat_kw("ASC")); false }
    Some({ alias_or_var: v, prop, desc })
  } else {
    None
  }
  let limit = if p.eat_kw("LIMIT") {
    match p.adv() {
      TInt(k) => k.to_int()
      _ => 100
    }
  } else {
    100
  }
  { patterns, where_expr, returns, order_by, limit }
}
