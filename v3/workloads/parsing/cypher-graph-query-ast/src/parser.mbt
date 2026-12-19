// Recursive-Descent + Pratt openCypher Parser

priv struct CyParser {
  tokens : Array[CyToken]
  mut pos : Int
  mut error_count : Int
}

fn CyParser::new(tokens : Array[CyToken]) -> CyParser {
  { tokens, pos: 0, error_count: 0 }
}

fn CyParser::peek(self : CyParser) -> CyToken {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    { kind: Eof, line: 0, col: 0 }
  }
}

fn CyParser::peek_at(self : CyParser, off : Int) -> CyToken {
  let i = self.pos + off
  if i >= 0 && i < self.tokens.length() {
    self.tokens[i]
  } else {
    { kind: Eof, line: 0, col: 0 }
  }
}

fn CyParser::advance(self : CyParser) -> CyToken {
  let t = self.peek()
  if self.pos < self.tokens.length() {
    self.pos = self.pos + 1
  }
  t
}

fn CyParser::eat(self : CyParser, kind : CyTokKind) -> Bool {
  if self.peek().kind == kind {
    let _ = self.advance()
    true
  } else {
    false
  }
}

fn CyParser::read_ident(self : CyParser) -> String {
  match self.peek().kind {
    Ident(s) => {
      let _ = self.advance()
      s
    }
    KwAs => { let _ = self.advance(); "as" }
    KwOn => { let _ = self.advance(); "on" }
    KwAll => { let _ = self.advance(); "all" }
    _ => {
      self.error_count = self.error_count + 1
      "__err"
    }
  }
}

fn CyParser::parse_map_entries(self : CyParser) -> Array[(String, CyExpr)] {
  let entries : Array[(String, CyExpr)] = []
  let _ = self.advance() // '{'
  while true {
    let k_tok = self.peek().kind
    if k_tok == RBrace || k_tok == Eof {
      let _ = self.advance()
      break
    }
    if k_tok == Comma {
      let _ = self.advance()
      continue
    }
    let k = self.read_ident()
    if !self.eat(Colon) {
      self.error_count = self.error_count + 1
    }
    let v = self.parse_expr(0)
    entries.push((k, v))
  }
  entries
}

fn CyParser::parse_node_pattern(self : CyParser) -> NodePattern {
  if !self.eat(LParen) {
    self.error_count = self.error_count + 1
  }
  let mut var_name : String? = None
  match self.peek().kind {
    Ident(s) => {
      let _ = self.advance()
      var_name = Some(s)
    }
    _ => ()
  }
  let labels : Array[String] = []
  while self.eat(Colon) {
    labels.push(self.read_ident())
  }
  let props : Array[(String, CyExpr)] = if self.peek().kind == LBrace {
    self.parse_map_entries()
  } else {
    []
  }
  if !self.eat(RParen) {
    self.error_count = self.error_count + 1
  }
  { var_name, labels, props }
}

fn CyParser::parse_rel_pattern(self : CyParser) -> RelPattern {
  let mut left_arrow = false
  if self.eat(ArrowLeft) {
    left_arrow = true
  } else if !self.eat(Minus) {
    self.error_count = self.error_count + 1
  }

  let mut var_name : String? = None
  let rel_types : Array[String] = []
  let mut range : HopRange? = None
  let mut props : Array[(String, CyExpr)] = []

  if self.eat(LBracket) {
    match self.peek().kind {
      Ident(s) => {
        let _ = self.advance()
        var_name = Some(s)
      }
      _ => ()
    }
    if self.eat(Colon) {
      rel_types.push(self.read_ident())
      while self.eat(Pipe) {
        let _ = self.eat(Colon)
        rel_types.push(self.read_ident())
      }
    }
    if self.eat(Star) {
      let mut min_h : Int? = None
      let mut max_h : Int? = None
      match self.peek().kind {
        IntLit(v) => {
          let _ = self.advance()
          min_h = Some(v.to_int())
          if self.eat(DotDot) {
            match self.peek().kind {
              IntLit(v2) => {
                let _ = self.advance()
                max_h = Some(v2.to_int())
              }
              _ => ()
            }
          } else {
            max_h = min_h
          }
        }
        DotDot => {
          let _ = self.advance()
          match self.peek().kind {
            IntLit(v2) => {
              let _ = self.advance()
              max_h = Some(v2.to_int())
            }
            _ => ()
          }
        }
        _ => ()
      }
      range = Some({ min_hops: min_h, max_hops: max_h })
    }
    if self.peek().kind == LBrace {
      props = self.parse_map_entries()
    }
    if !self.eat(RBracket) {
      self.error_count = self.error_count + 1
    }
  }

  let dir = if self.eat(ArrowRight) {
    if left_arrow { Undirected } else { Outgoing }
  } else if self.eat(Minus) {
    if left_arrow { Incoming } else { Undirected }
  } else {
    self.error_count = self.error_count + 1
    if left_arrow { Incoming } else { Undirected }
  }
  { var_name, rel_types, dir, range, props }
}

fn CyParser::parse_pattern_chain(self : CyParser) -> PatternChain {
  let start = self.parse_node_pattern()
  let steps : Array[PatternStep] = []
  while self.peek().kind == Minus || self.peek().kind == ArrowLeft {
    let rel = self.parse_rel_pattern()
    let node = self.parse_node_pattern()
    steps.push({ rel, node })
  }
  { start, steps }
}

fn CyParser::parse_pattern_part(self : CyParser) -> PatternPart {
  let mut path_var : String? = None
  match self.peek().kind {
    Ident(name) =>
      if self.peek_at(1).kind == Eq {
        let _ = self.advance()
        let _ = self.advance()
        path_var = Some(name)
      }
    _ => ()
  }
  if self.eat(KwShortestPath) {
    let _ = self.eat(LParen)
    let chain = self.parse_pattern_chain()
    let _ = self.eat(RParen)
    ShortestPattern(path_var, false, chain)
  } else if self.eat(KwAllShortestPaths) {
    let _ = self.eat(LParen)
    let chain = self.parse_pattern_chain()
    let _ = self.eat(RParen)
    ShortestPattern(path_var, true, chain)
  } else {
    PlainPattern(path_var, self.parse_pattern_chain())
  }
}

fn CyParser::parse_pattern_list(self : CyParser) -> Array[PatternPart] {
  let parts : Array[PatternPart] = [self.parse_pattern_part()]
  while self.eat(Comma) {
    parts.push(self.parse_pattern_part())
  }
  parts
}

fn CyParser::parse_primary(self : CyParser) -> CyExpr {
  let t = self.advance()
  let mut base : CyExpr = match t.kind {
    IntLit(v) => LitInt(v)
    FloatLit(v) => LitFloat(v)
    StrLit(s) => LitStr(s)
    KwTrue => LitBool(true)
    KwFalse => LitBool(false)
    KwNull => LitNull
    Param(p) => ParamRef(p)
    LBrace => {
      self.pos = self.pos - 1
      MapLit(self.parse_map_entries())
    }
    LBracket => {
      let is_comp = match self.peek().kind {
        Ident(_) => self.peek_at(1).kind == KwIn
        _ => false
      }
      if is_comp {
        let var_name = self.read_ident()
        let _ = self.eat(KwIn)
        let list_expr = self.parse_expr(0)
        let cond : CyExpr? = if self.eat(KwWhere) {
          Some(self.parse_expr(0))
        } else {
          None
        }
        let map_e : CyExpr? = if self.eat(Pipe) {
          Some(self.parse_expr(0))
        } else {
          None
        }
        if !self.eat(RBracket) {
          self.error_count = self.error_count + 1
        }
        ListComp(var_name, list_expr, cond, map_e)
      } else {
        let items : Array[CyExpr] = []
        while true {
          let k = self.peek().kind
          if k == RBracket || k == Eof {
            let _ = self.advance()
            break
          }
          if k == Comma {
            let _ = self.advance()
            continue
          }
          items.push(self.parse_expr(0))
        }
        ListLit(items)
      }
    }
    LParen => {
      let is_pat = match self.peek().kind {
        LParen | Colon => true
        Ident(_) => {
          let k1 = self.peek_at(1).kind
          k1 == Colon || k1 == RParen
        }
        _ => false
      }
      if is_pat {
        self.pos = self.pos - 1
        PatternPred(self.parse_pattern_chain())
      } else {
        let e = self.parse_expr(0)
        if !self.eat(RParen) {
          self.error_count = self.error_count + 1
        }
        e
      }
    }
    KwCase => {
      let subject : CyExpr? = if self.peek().kind == KwWhen {
        None
      } else {
        Some(self.parse_expr(0))
      }
      let whens : Array[(CyExpr, CyExpr)] = []
      while self.eat(KwWhen) {
        let w = self.parse_expr(0)
        if !self.eat(KwThen) {
          self.error_count = self.error_count + 1
        }
        let th = self.parse_expr(0)
        whens.push((w, th))
      }
      let els : CyExpr? = if self.eat(KwElse) {
        Some(self.parse_expr(0))
      } else {
        None
      }
      if !self.eat(KwEnd) {
        self.error_count = self.error_count + 1
      }
      CaseExpr(subject, whens, els)
    }
    KwExists => {
      let _ = self.eat(LParen)
      let inner = if self.peek().kind == LParen {
        PatternPred(self.parse_pattern_chain())
      } else {
        self.parse_expr(0)
      }
      let _ = self.eat(RParen)
      FuncCall("exists", false, [inner])
    }
    Ident(name) =>
      if self.eat(LParen) {
        if to_upper_ascii(name) == "COUNT" && self.eat(Star) {
          let _ = self.eat(RParen)
          CountStar
        } else {
          let distinct = self.eat(KwDistinct)
          let args : Array[CyExpr] = []
          while true {
            let k = self.peek().kind
            if k == RParen || k == Eof {
              let _ = self.advance()
              break
            }
            if k == Comma {
              let _ = self.advance()
              continue
            }
            args.push(self.parse_expr(0))
          }
          FuncCall(name, distinct, args)
        }
      } else {
        VarRef(name)
      }
    KwNot => Unary(UnNot, self.parse_expr(3))
    Minus => Unary(UnNeg, self.parse_expr(10))
    _ => {
      self.error_count = self.error_count + 1
      LitNull
    }
  }

  // Postfix property access & list subscript/slice & IS (NOT) NULL
  while true {
    if self.eat(Dot) {
      base = PropAccess(base, self.read_ident())
    } else if self.eat(LBracket) {
      let first : CyExpr? = if self.peek().kind == DotDot {
        None
      } else {
        Some(self.parse_expr(0))
      }
      if self.eat(DotDot) {
        let second : CyExpr? = if self.peek().kind == RBracket {
          None
        } else {
          Some(self.parse_expr(0))
        }
        let _ = self.eat(RBracket)
        base = ListSlice(base, first, second)
      } else {
        let _ = self.eat(RBracket)
        let idx = match first {
          Some(e) => e
          None => LitInt(0L)
        }
        base = Subscript(base, idx)
      }
    } else if self.eat(KwIs) {
      let is_not = self.eat(KwNot)
      let _ = self.eat(KwNull)
      base = Unary(if is_not { UnIsNotNull } else { UnIsNull }, base)
    } else {
      break
    }
  }
  base
}

fn infix_bp(k : CyTokKind) -> (Int, CyBinOp)? {
  match k {
    KwOr => Some((1, OpOr))
    KwXor => Some((2, OpXor))
    KwAnd => Some((3, OpAnd))
    Eq => Some((5, OpEq))
    NotEq => Some((5, OpNeq))
    RegexEq => Some((5, OpRegex))
    Lt => Some((5, OpLt))
    LtEq => Some((5, OpLte))
    Gt => Some((5, OpGt))
    GtEq => Some((5, OpGte))
    KwIn => Some((6, OpIn))
    KwStarts => Some((6, OpStartsWith))
    KwEnds => Some((6, OpEndsWith))
    KwContains => Some((6, OpContains))
    Plus => Some((7, OpAdd))
    Minus => Some((7, OpSub))
    Star => Some((8, OpMul))
    Slash => Some((8, OpDiv))
    Percent => Some((8, OpMod))
    Caret => Some((9, OpPow))
    _ => None
  }
}

fn CyParser::parse_expr(self : CyParser, min_bp : Int) -> CyExpr {
  let mut lhs = self.parse_primary()
  while true {
    match infix_bp(self.peek().kind) {
      None => break
      Some((bp, op)) => {
        if bp < min_bp {
          break
        }
        let _ = self.advance()
        match op {
          OpStartsWith | OpEndsWith => { let _ = self.eat(KwWith) }
          _ => ()
        }
        let rhs = self.parse_expr(bp + 1)
        lhs = Binary(op, lhs, rhs)
      }
    }
  }
  lhs
}

fn CyParser::parse_return_items(self : CyParser) -> (Bool, Array[ReturnItem], Array[OrderItem], CyExpr?, CyExpr?) {
  let distinct = self.eat(KwDistinct)
  let items : Array[ReturnItem] = []
  while true {
    let e = if self.eat(Star) {
      VarRef("*")
    } else {
      self.parse_expr(0)
    }
    let al : String? = if self.eat(KwAs) {
      Some(self.read_ident())
    } else {
      None
    }
    items.push({ expr: e, alias_name: al })
    if !self.eat(Comma) {
      break
    }
  }
  let order_by : Array[OrderItem] = []
  if self.eat(KwOrder) {
    let _ = self.eat(KwBy)
    while true {
      let oe = self.parse_expr(0)
      let desc = if self.eat(KwDesc) {
        true
      } else {
        let _ = self.eat(KwAsc)
        false
      }
      order_by.push({ expr: oe, desc })
      if !self.eat(Comma) {
        break
      }
    }
  }
  let skip_e : CyExpr? = if self.eat(KwSkip) { Some(self.parse_expr(0)) } else { None }
  let limit_e : CyExpr? = if self.eat(KwLimit) { Some(self.parse_expr(0)) } else { None }
  (distinct, items, order_by, skip_e, limit_e)
}

fn CyParser::parse_set_items(self : CyParser) -> Array[SetItem] {
  let items : Array[SetItem] = []
  while true {
    let vname = self.read_ident()
    if self.peek().kind == Colon {
      let lbls : Array[String] = []
      while self.eat(Colon) {
        lbls.push(self.read_ident())
      }
      items.push(SetLabel(vname, lbls))
    } else if self.eat(Dot) {
      let prop = self.read_ident()
      let _ = self.eat(Eq)
      let val = self.parse_expr(0)
      items.push(SetProp(VarRef(vname), prop, val))
    } else if self.eat(PlusEq) || self.eat(Eq) {
      items.push(SetAddMap(vname, self.parse_expr(0)))
    }
    if !self.eat(Comma) {
      break
    }
  }
  items
}

fn CyParser::parse_single_query(self : CyParser) -> SingleQuery {
  let clauses : Array[CyClause] = []
  while true {
    let k = self.peek().kind
    if k == Eof || k == KwUnion {
      break
    }
    if self.eat(KwOptional) {
      let _ = self.eat(KwMatch)
      let pats = self.parse_pattern_list()
      let wh : CyExpr? = if self.eat(KwWhere) { Some(self.parse_expr(0)) } else { None }
      clauses.push(MatchClause(true, pats, wh))
    } else if self.eat(KwMatch) {
      let pats = self.parse_pattern_list()
      let wh : CyExpr? = if self.eat(KwWhere) { Some(self.parse_expr(0)) } else { None }
      clauses.push(MatchClause(false, pats, wh))
    } else if self.eat(KwUnwind) {
      let e = self.parse_expr(0)
      let _ = self.eat(KwAs)
      let v = self.read_ident()
      clauses.push(UnwindClause(e, v))
    } else if self.eat(KwWith) {
      let (d, items, ord, sk, lm) = self.parse_return_items()
      let wh : CyExpr? = if self.eat(KwWhere) { Some(self.parse_expr(0)) } else { None }
      clauses.push(WithClause(d, items, ord, sk, lm, wh))
    } else if self.eat(KwReturn) {
      let (d, items, ord, sk, lm) = self.parse_return_items()
      clauses.push(ReturnClause(d, items, ord, sk, lm))
    } else if self.eat(KwCreate) {
      clauses.push(CreateClause(self.parse_pattern_list()))
    } else if self.eat(KwMerge) {
      let pat = self.parse_pattern_part()
      let actions : Array[MergeAction] = []
      while self.eat(KwOn) {
        if self.eat(KwCreate) {
          let _ = self.eat(KwSet)
          actions.push(OnCreate(self.parse_set_items()))
        } else if self.eat(KwMatch) {
          let _ = self.eat(KwSet)
          actions.push(OnMatch(self.parse_set_items()))
        } else {
          break
        }
      }
      clauses.push(MergeClause(pat, actions))
    } else if self.eat(KwSet) {
      clauses.push(SetClause(self.parse_set_items()))
    } else if self.eat(KwDetach) {
      let _ = self.eat(KwDelete)
      let targets : Array[CyExpr] = [self.parse_expr(0)]
      while self.eat(Comma) {
        targets.push(self.parse_expr(0))
      }
      clauses.push(DeleteClause(true, targets))
    } else if self.eat(KwDelete) {
      let targets : Array[CyExpr] = [self.parse_expr(0)]
      while self.eat(Comma) {
        targets.push(self.parse_expr(0))
      }
      clauses.push(DeleteClause(false, targets))
    } else if self.eat(KwCall) {
      let buf = StringBuilder(capacity=24)
      buf.write_string(self.read_ident())
      while self.eat(Dot) {
        buf.write_char('.')
        buf.write_string(self.read_ident())
      }
      let args : Array[CyExpr] = []
      if self.eat(LParen) {
        while true {
          let ak = self.peek().kind
          if ak == RParen || ak == Eof {
            let _ = self.advance()
            break
          }
          if ak == Comma {
            let _ = self.advance()
            continue
          }
          args.push(self.parse_expr(0))
        }
      }
      let yields : Array[String] = []
      if self.eat(KwYield) {
        yields.push(self.read_ident())
        while self.eat(Comma) {
          yields.push(self.read_ident())
        }
      }
      clauses.push(CallClause(buf.to_string(), args, yields))
    } else {
      self.error_count = self.error_count + 1
      let _ = self.advance()
    }
  }
  { clauses, }
}

fn parse_cypher_query(src : String) -> (CyQuery, Int) {
  let toks = tokenize_cypher(src)
  let p = CyParser::new(toks)
  let first = p.parse_single_query()
  let mut q : CyQuery = Single(first)
  if p.eat(KwUnion) {
    let all = p.eat(KwAll)
    let rest_sq = p.parse_single_query()
    q = Union(first, all, Single(rest_sq))
  }
  (q, p.error_count)
}
