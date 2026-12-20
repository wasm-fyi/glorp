///|
pub struct SparqlParser {
  toks : Array[STok]
  mut pos : Int
  prefixes : @hashmap.HashMap[String, String]
}

///|
pub fn SparqlParser::new(toks : Array[STok]) -> SparqlParser {
  { toks, pos: 0, prefixes: @hashmap.HashMap::new() }
}

///|
fn SparqlParser::cur(self : SparqlParser) -> STok {
  if self.pos < self.toks.length() {
    self.toks[self.pos]
  } else {
    self.toks[self.toks.length() - 1]
  }
}

///|
fn SparqlParser::bump(self : SparqlParser) -> STok {
  let t = self.cur()
  if self.pos < self.toks.length() - 1 {
    self.pos += 1
  }
  t
}

///|
fn SparqlParser::resolve_pname(self : SparqlParser, prefix : String, local_name : String) -> Term {
  match self.prefixes.get(prefix) {
    Some(ns) => TIri(ns + local_name)
    None => TPrefixed(prefix, local_name)
  }
}

///|
fn SparqlParser::parse_iri_or_pname(self : SparqlParser) -> Term raise SparqlError {
  let t = self.cur()
  match t.kind {
    IriRef(u) => {
      ignore(self.bump())
      TIri(u)
    }
    PName(p, l) => {
      ignore(self.bump())
      self.resolve_pname(p, l)
    }
    _ => raise SparqlParseError("expected IRI or prefixed name", t.line, t.col)
  }
}

///|
fn SparqlParser::parse_path_primary(self : SparqlParser) -> PropertyPath raise SparqlError {
  let t = self.cur()
  match t.kind {
    IriRef(u) => {
      ignore(self.bump())
      PPLink(TIri(u))
    }
    PName(p, l) => {
      ignore(self.bump())
      PPLink(self.resolve_pname(p, l))
    }
    KwA => {
      ignore(self.bump())
      PPLink(TRdfTypeA)
    }
    LParen => {
      ignore(self.bump())
      let inner = self.parse_path()
      if !(self.cur().kind is RParen) {
        raise SparqlParseError("expected ')' in property path", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      inner
    }
    Bang => {
      ignore(self.bump())
      let items : Array[Term] = []
      if self.cur().kind is LParen {
        ignore(self.bump())
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          if self.cur().kind is Caret {
            ignore(self.bump())
          }
          if self.cur().kind is KwA {
            ignore(self.bump())
            items.push(TRdfTypeA)
          } else {
            items.push(self.parse_iri_or_pname())
          }
          if self.cur().kind is Pipe {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.cur().kind is RParen {
          ignore(self.bump())
        }
      } else if self.cur().kind is KwA {
        ignore(self.bump())
        items.push(TRdfTypeA)
      } else {
        items.push(self.parse_iri_or_pname())
      }
      PPNegatedSet(items)
    }
    _ => raise SparqlParseError("expected property path element", t.line, t.col)
  }
}

///|
fn SparqlParser::parse_path_elt(self : SparqlParser) -> PropertyPath raise SparqlError {
  let inv = if self.cur().kind is Caret {
    ignore(self.bump())
    true
  } else {
    false
  }
  let mut p = self.parse_path_primary()
  if inv {
    p = PPInverse(p)
  }
  match self.cur().kind {
    Star => {
      ignore(self.bump())
      PPZeroOrMore(p)
    }
    Plus => {
      ignore(self.bump())
      PPOneOrMore(p)
    }
    Question => {
      ignore(self.bump())
      PPZeroOrOne(p)
    }
    _ => p
  }
}

///|
fn SparqlParser::parse_path_seq(self : SparqlParser) -> PropertyPath raise SparqlError {
  let mut lhs = self.parse_path_elt()
  while self.cur().kind is Slash {
    ignore(self.bump())
    lhs = PPSeq(lhs, self.parse_path_elt())
  }
  lhs
}

///|
pub fn SparqlParser::parse_path(self : SparqlParser) -> PropertyPath raise SparqlError {
  let mut lhs = self.parse_path_seq()
  while self.cur().kind is Pipe {
    ignore(self.bump())
    lhs = PPAlt(lhs, self.parse_path_seq())
  }
  lhs
}

///|
fn SparqlParser::parse_term(self : SparqlParser) -> Term raise SparqlError {
  let t = self.cur()
  match t.kind {
    Var(v) => {
      ignore(self.bump())
      TVar(v)
    }
    IriRef(u) => {
      ignore(self.bump())
      TIri(u)
    }
    PName(p, l) => {
      ignore(self.bump())
      self.resolve_pname(p, l)
    }
    BlankNode(b) => {
      ignore(self.bump())
      TBlank(b)
    }
    IntLit(v) => {
      ignore(self.bump())
      TIntLit(v)
    }
    DecLit(s) => {
      ignore(self.bump())
      TFloatLit(s)
    }
    KwTrue => {
      ignore(self.bump())
      TBoolLit(true)
    }
    KwFalse => {
      ignore(self.bump())
      TBoolLit(false)
    }
    StrLit(lex) => {
      ignore(self.bump())
      match self.cur().kind {
        LangTag(lang) => {
          ignore(self.bump())
          TLiteral(lex, Some(lang), None)
        }
        CaretCaret => {
          ignore(self.bump())
          let dt = match self.parse_iri_or_pname() {
            TIri(u) => u
            TPrefixed(p, l) => p + ":" + l
            _ => ""
          }
          TLiteral(lex, None, Some(dt))
        }
        _ => TLiteral(lex, None, None)
      }
    }
    LBracket => {
      ignore(self.bump())
      let props : Array[(PropertyPath, Term)] = []
      while !(self.cur().kind is RBracket) && !(self.cur().kind is Eof) {
        let pred = self.parse_path()
        while true {
          let obj = self.parse_term()
          props.push((pred, obj))
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.cur().kind is Semi {
          ignore(self.bump())
        } else {
          break
        }
      }
      if !(self.cur().kind is RBracket) {
        raise SparqlParseError("expected ']'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      TBlankPropList(props)
    }
    LParen => {
      ignore(self.bump())
      let items : Array[Term] = []
      while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
        items.push(self.parse_term())
      }
      if !(self.cur().kind is RParen) {
        raise SparqlParseError("expected ')'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      TCollection(items)
    }
    _ => raise SparqlParseError("expected RDF term", t.line, t.col)
  }
}

///|
fn SparqlParser::parse_verb(self : SparqlParser) -> PropertyPath raise SparqlError {
  if self.cur().kind is Var(v) {
    ignore(self.bump())
    PPLink(TVar(v))
  } else {
    self.parse_path()
  }
}

///|
fn SparqlParser::parse_triples_block(self : SparqlParser) -> Array[TriplePattern] raise SparqlError {
  let triples : Array[TriplePattern] = []
  while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
    match self.cur().kind {
      KwOptional | KwGraph | KwMinus | KwFilter | KwBind | KwValues | LBrace =>
        break
      _ => ()
    }
    let subj = self.parse_term()
    while true {
      if self.cur().kind is Semi {
        ignore(self.bump())
        continue
      }
      if self.cur().kind is Dot || self.cur().kind is RBrace {
        break
      }
      let pred = self.parse_verb()
      while true {
        let obj = self.parse_term()
        triples.push({ subject: subj, predicate: pred, object: obj })
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.cur().kind is Semi {
        ignore(self.bump())
      } else {
        break
      }
    }
    if self.cur().kind is Dot {
      ignore(self.bump())
    } else {
      break
    }
  }
  triples
}

///|
fn SparqlParser::parse_filter_primary(self : SparqlParser) -> FilterExpr raise SparqlError {
  let t = self.cur()
  match t.kind {
    LParen => {
      ignore(self.bump())
      let e = self.parse_filter_expr()
      if !(self.cur().kind is RParen) {
        raise SparqlParseError("expected ')'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      e
    }
    Bang => {
      ignore(self.bump())
      FEUnOp("!", self.parse_filter_primary())
    }
    MinusOp => {
      ignore(self.bump())
      FEUnOp("-", self.parse_filter_primary())
    }
    Plus => {
      ignore(self.bump())
      FEUnOp("+", self.parse_filter_primary())
    }
    KwExists => {
      ignore(self.bump())
      FEExists(self.parse_group_graph_pattern())
    }
    KwNot => {
      ignore(self.bump())
      if self.cur().kind is KwExists {
        ignore(self.bump())
        FENotExists(self.parse_group_graph_pattern())
      } else {
        FEUnOp("NOT", self.parse_filter_primary())
      }
    }
    Var(v) => {
      ignore(self.bump())
      FEVar(v)
    }
    Ident(name) => {
      ignore(self.bump())
      let args : Array[FilterExpr] = []
      if self.cur().kind is LParen {
        ignore(self.bump())
        if self.cur().kind is KwDistinct {
          ignore(self.bump())
        }
        if self.cur().kind is Star {
          ignore(self.bump())
          args.push(FEVar("*"))
        } else {
          while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
            args.push(self.parse_filter_expr())
            if self.cur().kind is Comma {
              ignore(self.bump())
            } else {
              break
            }
          }
        }
        if !(self.cur().kind is RParen) {
          raise SparqlParseError("expected ')' in call", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
      }
      FECall(ascii_upper(name), args)
    }
    IriRef(u) => {
      ignore(self.bump())
      if self.cur().kind is LParen {
        ignore(self.bump())
        let args : Array[FilterExpr] = []
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          args.push(self.parse_filter_expr())
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.cur().kind is RParen {
          ignore(self.bump())
        }
        FECall(u, args)
      } else {
        FETerm(TIri(u))
      }
    }
    PName(p, l) => {
      ignore(self.bump())
      let resolved = self.resolve_pname(p, l)
      if self.cur().kind is LParen {
        ignore(self.bump())
        let args : Array[FilterExpr] = []
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          args.push(self.parse_filter_expr())
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.cur().kind is RParen {
          ignore(self.bump())
        }
        FECall(p + ":" + l, args)
      } else {
        FETerm(resolved)
      }
    }
    _ => FETerm(self.parse_term())
  }
}

///|
fn SparqlParser::parse_filter_mul(self : SparqlParser) -> FilterExpr raise SparqlError {
  let mut lhs = self.parse_filter_primary()
  while true {
    match self.cur().kind {
      Star => {
        ignore(self.bump())
        lhs = FEBinOp("*", lhs, self.parse_filter_primary())
      }
      Slash => {
        ignore(self.bump())
        lhs = FEBinOp("/", lhs, self.parse_filter_primary())
      }
      _ => break
    }
  }
  lhs
}

///|
fn SparqlParser::parse_filter_add(self : SparqlParser) -> FilterExpr raise SparqlError {
  let mut lhs = self.parse_filter_mul()
  while true {
    match self.cur().kind {
      Plus => {
        ignore(self.bump())
        lhs = FEBinOp("+", lhs, self.parse_filter_mul())
      }
      MinusOp => {
        ignore(self.bump())
        lhs = FEBinOp("-", lhs, self.parse_filter_mul())
      }
      _ => break
    }
  }
  lhs
}

///|
fn SparqlParser::parse_filter_cmp(self : SparqlParser) -> FilterExpr raise SparqlError {
  let lhs = self.parse_filter_add()
  match self.cur().kind {
    Eq => {
      ignore(self.bump())
      FEBinOp("=", lhs, self.parse_filter_add())
    }
    NotEq => {
      ignore(self.bump())
      FEBinOp("!=", lhs, self.parse_filter_add())
    }
    Lt => {
      ignore(self.bump())
      FEBinOp("<", lhs, self.parse_filter_add())
    }
    LtEq => {
      ignore(self.bump())
      FEBinOp("<=", lhs, self.parse_filter_add())
    }
    Gt => {
      ignore(self.bump())
      FEBinOp(">", lhs, self.parse_filter_add())
    }
    GtEq => {
      ignore(self.bump())
      FEBinOp(">=", lhs, self.parse_filter_add())
    }
    KwIn | KwNot => {
      let neg = if self.cur().kind is KwNot {
        ignore(self.bump())
        true
      } else {
        false
      }
      if !(self.cur().kind is KwIn) {
        raise SparqlParseError("expected IN", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SparqlParseError("expected '(' after IN", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let items : Array[FilterExpr] = []
      while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
        items.push(self.parse_filter_expr())
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.cur().kind is RParen {
        ignore(self.bump())
      }
      FEIn(neg, lhs, items)
    }
    _ => lhs
  }
}

///|
fn SparqlParser::parse_filter_and(self : SparqlParser) -> FilterExpr raise SparqlError {
  let mut lhs = self.parse_filter_cmp()
  while self.cur().kind is AmpAmp {
    ignore(self.bump())
    lhs = FEBinOp("&&", lhs, self.parse_filter_cmp())
  }
  lhs
}

///|
pub fn SparqlParser::parse_filter_expr(self : SparqlParser) -> FilterExpr raise SparqlError {
  let mut lhs = self.parse_filter_and()
  while self.cur().kind is PipePipe {
    ignore(self.bump())
    lhs = FEBinOp("||", lhs, self.parse_filter_and())
  }
  lhs
}

///|
fn SparqlParser::parse_values_clause(self : SparqlParser) -> GraphGroup raise SparqlError {
  ignore(self.bump()) // VALUES
  let vars : Array[String] = []
  let rows : Array[Array[Term?]] = []
  if self.cur().kind is LParen {
    ignore(self.bump())
    while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
      match self.cur().kind {
        Var(v) => {
          ignore(self.bump())
          vars.push(v)
        }
        _ => raise SparqlParseError("expected var in VALUES", self.cur().line, self.cur().col)
      }
    }
    if self.cur().kind is RParen {
      ignore(self.bump())
    }
    if self.cur().kind is LBrace {
      ignore(self.bump())
      while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
        if self.cur().kind is LParen {
          ignore(self.bump())
          let row : Array[Term?] = []
          while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
            if self.cur().kind is KwUndef {
              ignore(self.bump())
              row.push(None)
            } else {
              row.push(Some(self.parse_term()))
            }
          }
          if self.cur().kind is RParen {
            ignore(self.bump())
          }
          rows.push(row)
        } else {
          break
        }
      }
      if self.cur().kind is RBrace {
        ignore(self.bump())
      }
    }
  } else if self.cur().kind is Var(v) {
    ignore(self.bump())
    vars.push(v)
    if self.cur().kind is LBrace {
      ignore(self.bump())
      while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
        if self.cur().kind is KwUndef {
          ignore(self.bump())
          rows.push([None])
        } else {
          rows.push([Some(self.parse_term())])
        }
      }
      if self.cur().kind is RBrace {
        ignore(self.bump())
      }
    }
  }
  GGValues(vars, rows)
}

///|
pub fn SparqlParser::parse_group_graph_pattern(
  self : SparqlParser,
) -> GraphGroup raise SparqlError {
  if !(self.cur().kind is LBrace) {
    raise SparqlParseError("expected '{'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())

  if self.cur().kind is KwSelect {
    let sc = self.parse_select_clause()
    if self.cur().kind is KwWhere {
      ignore(self.bump())
    }
    let body = self.parse_group_graph_pattern()
    let mods = self.parse_solution_modifiers()
    if !(self.cur().kind is RBrace) {
      raise SparqlParseError("expected '}' after subselect", self.cur().line, self.cur().col)
    }
    ignore(self.bump())
    return GGSubSelect(sc, body, mods)
  }

  let nodes : Array[GraphGroup] = []
  while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
    match self.cur().kind {
      KwOptional => {
        ignore(self.bump())
        nodes.push(GGOptional(self.parse_group_graph_pattern()))
      }
      KwMinus => {
        ignore(self.bump())
        nodes.push(GGMinus(self.parse_group_graph_pattern()))
      }
      KwGraph => {
        ignore(self.bump())
        let g = self.parse_term()
        nodes.push(GGGraph(g, self.parse_group_graph_pattern()))
      }
      KwFilter => {
        ignore(self.bump())
        let fe = match self.cur().kind {
          KwExists => {
            ignore(self.bump())
            FEExists(self.parse_group_graph_pattern())
          }
          KwNot => {
            ignore(self.bump())
            if !(self.cur().kind is KwExists) {
              raise SparqlParseError("expected EXISTS after FILTER NOT", self.cur().line, self.cur().col)
            }
            ignore(self.bump())
            FENotExists(self.parse_group_graph_pattern())
          }
          _ => {
            if !(self.cur().kind is LParen) {
              raise SparqlParseError("expected '(' after FILTER", self.cur().line, self.cur().col)
            }
            ignore(self.bump())
            let inner = self.parse_filter_expr()
            if !(self.cur().kind is RParen) {
              raise SparqlParseError("expected ')' after FILTER", self.cur().line, self.cur().col)
            }
            ignore(self.bump())
            inner
          }
        }
        nodes.push(GGFilter(fe))
      }
      KwBind => {
        ignore(self.bump())
        if !(self.cur().kind is LParen) {
          raise SparqlParseError("expected '(' after BIND", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        let expr = self.parse_filter_expr()
        if !(self.cur().kind is KwAs) {
          raise SparqlParseError("expected AS in BIND", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        let vname = match self.cur().kind {
          Var(v) => {
            ignore(self.bump())
            v
          }
          _ => raise SparqlParseError("expected var in BIND", self.cur().line, self.cur().col)
        }
        if !(self.cur().kind is RParen) {
          raise SparqlParseError("expected ')' after BIND", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        nodes.push(GGBind(expr, vname))
      }
      KwValues => nodes.push(self.parse_values_clause())
      LBrace => {
        let first = self.parse_group_graph_pattern()
        if self.cur().kind is KwUnion {
          let branches : Array[GraphGroup] = [first]
          while self.cur().kind is KwUnion {
            ignore(self.bump())
            branches.push(self.parse_group_graph_pattern())
          }
          nodes.push(GGUnion(branches))
        } else {
          nodes.push(first)
        }
      }
      Dot => ignore(self.bump())
      _ => {
        let bgp = self.parse_triples_block()
        if bgp.length() > 0 {
          nodes.push(GGBgp(bgp))
        } else {
          break
        }
      }
    }
  }
  if !(self.cur().kind is RBrace) {
    raise SparqlParseError("expected '}'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  GGJoin(nodes)
}

///|
fn SparqlParser::parse_select_clause(self : SparqlParser) -> SelectClause raise SparqlError {
  ignore(self.bump()) // SELECT
  let mut distinct = false
  let mut reduced = false
  if self.cur().kind is KwDistinct {
    ignore(self.bump())
    distinct = true
  } else if self.cur().kind is KwReduced {
    ignore(self.bump())
    reduced = true
  }
  if self.cur().kind is Star {
    ignore(self.bump())
    return { distinct, reduced, proj: ProjStar }
  }
  let items : Array[(String, FilterExpr?)] = []
  while !(self.cur().kind is KwWhere) && !(self.cur().kind is KwFrom) && !(self.cur().kind is LBrace) && !(self.cur().kind is Eof) {
    match self.cur().kind {
      Var(v) => {
        ignore(self.bump())
        items.push((v, None))
      }
      LParen => {
        ignore(self.bump())
        let expr = self.parse_filter_expr()
        if !(self.cur().kind is KwAs) {
          raise SparqlParseError("expected AS in SELECT expr", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        let vname = match self.cur().kind {
          Var(v) => {
            ignore(self.bump())
            v
          }
          _ => raise SparqlParseError("expected var after AS", self.cur().line, self.cur().col)
        }
        if !(self.cur().kind is RParen) {
          raise SparqlParseError("expected ')' in SELECT expr", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        items.push((vname, Some(expr)))
      }
      _ => break
    }
  }
  { distinct, reduced, proj: ProjItems(items) }
}

///|
fn SparqlParser::parse_solution_modifiers(self : SparqlParser) -> SolutionModifiers raise SparqlError {
  let group_by : Array[FilterExpr] = []
  if self.cur().kind is KwGroup {
    ignore(self.bump())
    if self.cur().kind is KwBy {
      ignore(self.bump())
    }
    while !(self.cur().kind is KwHaving) && !(self.cur().kind is KwOrder) && !(self.cur().kind is KwLimit) && !(self.cur().kind is KwOffset) && !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
      match self.cur().kind {
        Var(v) => {
          ignore(self.bump())
          group_by.push(FEVar(v))
        }
        LParen => group_by.push(self.parse_filter_primary())
        _ => break
      }
    }
  }
  let having : Array[FilterExpr] = []
  if self.cur().kind is KwHaving {
    ignore(self.bump())
    while self.cur().kind is LParen {
      having.push(self.parse_filter_primary())
    }
  }
  let order_by : Array[OrderCond] = []
  if self.cur().kind is KwOrder {
    ignore(self.bump())
    if self.cur().kind is KwBy {
      ignore(self.bump())
    }
    while !(self.cur().kind is KwLimit) && !(self.cur().kind is KwOffset) && !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
      match self.cur().kind {
        KwAsc => {
          ignore(self.bump())
          order_by.push({ desc: false, expr: self.parse_filter_primary() })
        }
        KwDesc => {
          ignore(self.bump())
          order_by.push({ desc: true, expr: self.parse_filter_primary() })
        }
        Var(v) => {
          ignore(self.bump())
          order_by.push({ desc: false, expr: FEVar(v) })
        }
        LParen => order_by.push({ desc: false, expr: self.parse_filter_primary() })
        _ => break
      }
    }
  }
  let mut limit : Int64? = None
  let mut offset : Int64? = None
  while self.cur().kind is KwLimit || self.cur().kind is KwOffset {
    if self.cur().kind is KwLimit {
      ignore(self.bump())
      match self.cur().kind {
        IntLit(v) => {
          ignore(self.bump())
          limit = Some(v)
        }
        _ => raise SparqlParseError("expected integer after LIMIT", self.cur().line, self.cur().col)
      }
    } else {
      ignore(self.bump())
      match self.cur().kind {
        IntLit(v) => {
          ignore(self.bump())
          offset = Some(v)
        }
        _ => raise SparqlParseError("expected integer after OFFSET", self.cur().line, self.cur().col)
      }
    }
  }
  { group_by, having, order_by, limit, offset }
}

///|
pub fn SparqlParser::parse_query(self : SparqlParser) -> SparqlQuery raise SparqlError {
  let mut base_uri : String? = None
  while self.cur().kind is KwBase || self.cur().kind is KwPrefix {
    if self.cur().kind is KwBase {
      ignore(self.bump())
      match self.cur().kind {
        IriRef(u) => {
          ignore(self.bump())
          base_uri = Some(u)
        }
        _ => raise SparqlParseError("expected IRI after BASE", self.cur().line, self.cur().col)
      }
    } else {
      ignore(self.bump())
      let prefix = match self.cur().kind {
        PName(p, _) => {
          ignore(self.bump())
          p
        }
        _ => raise SparqlParseError("expected prefix:", self.cur().line, self.cur().col)
      }
      let uri = match self.cur().kind {
        IriRef(u) => {
          ignore(self.bump())
          u
        }
        _ => raise SparqlParseError("expected IRI in PREFIX", self.cur().line, self.cur().col)
      }
      self.prefixes.set(prefix, uri)
    }
  }

  let kind = match self.cur().kind {
    KwSelect => {
      let sc = self.parse_select_clause()
      while self.cur().kind is KwFrom {
        ignore(self.bump())
        if self.cur().kind is KwNamed {
          ignore(self.bump())
        }
        ignore(self.parse_iri_or_pname())
      }
      if self.cur().kind is KwWhere {
        ignore(self.bump())
      }
      let body = self.parse_group_graph_pattern()
      let mods = self.parse_solution_modifiers()
      QSelect(sc, body, mods)
    }
    KwConstruct => {
      ignore(self.bump())
      if !(self.cur().kind is LBrace) {
        raise SparqlParseError("expected '{' in CONSTRUCT", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let tmpl = self.parse_triples_block()
      if !(self.cur().kind is RBrace) {
        raise SparqlParseError("expected '}' in CONSTRUCT", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      if self.cur().kind is KwWhere {
        ignore(self.bump())
      }
      let body = self.parse_group_graph_pattern()
      let mods = self.parse_solution_modifiers()
      QConstruct(tmpl, body, mods)
    }
    KwAsk => {
      ignore(self.bump())
      if self.cur().kind is KwWhere {
        ignore(self.bump())
      }
      QAsk(self.parse_group_graph_pattern())
    }
    _ => raise SparqlParseError("expected SELECT/CONSTRUCT/ASK", self.cur().line, self.cur().col)
  }
  { base_uri, prefixes: self.prefixes, kind }
}
