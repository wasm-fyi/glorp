///|
pub struct SolParser {
  toks : Array[SolTok]
  mut pos : Int
}

///|
pub fn SolParser::new(toks : Array[SolTok]) -> SolParser {
  { toks, pos: 0 }
}

///|
fn SolParser::cur(self : SolParser) -> SolTok {
  if self.pos < self.toks.length() {
    self.toks[self.pos]
  } else {
    self.toks[self.toks.length() - 1]
  }
}

///|
fn SolParser::peek_at(self : SolParser, off : Int) -> SolTokKind {
  let idx = self.pos + off
  if idx < self.toks.length() {
    self.toks[idx].kind
  } else {
    Eof
  }
}

///|
fn SolParser::bump(self : SolParser) -> SolTok {
  let t = self.cur()
  if self.pos < self.toks.length() - 1 {
    self.pos += 1
  }
  t
}

///|
fn SolParser::expect_semi(self : SolParser) -> Unit raise SolidityError {
  if !(self.cur().kind is Semi) {
    raise SolParseError("expected ';'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
}

///|
fn SolParser::expect_ident(self : SolParser) -> String raise SolidityError {
  let t = self.cur()
  match t.kind {
    Ident(s) => {
      ignore(self.bump())
      s
    }
    KwError => {
      ignore(self.bump())
      "error"
    }
    KwType => {
      ignore(self.bump())
      "type"
    }
    _ => raise SolParseError("expected identifier", t.line, t.col)
  }
}

///|
fn is_elem_type_name(s : String) -> Bool {
  if s == "address" || s == "bool" || s == "string" || s == "bytes" {
    return true
  }
  if s.has_prefix("uint") || s.has_prefix("int") || s.has_prefix("bytes") {
    return true
  }
  false
}

///|
fn is_unit_ident(s : String) -> Bool {
  match s {
    "wei" | "gwei" | "ether" | "seconds" | "minutes" | "hours" | "days" | "weeks" => true
    _ => false
  }
}

///|
pub fn SolParser::parse_type(self : SolParser) -> TypeName raise SolidityError {
  let mut ty : TypeName = match self.cur().kind {
    KwMapping => {
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' after mapping", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let kty = self.parse_type()
      let kname : String? = match self.cur().kind {
        Ident(s) => {
          ignore(self.bump())
          Some(s)
        }
        _ => None
      }
      if !(self.cur().kind is Arrow) {
        raise SolParseError("expected '=>' in mapping", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let vty = self.parse_type()
      let vname : String? = match self.cur().kind {
        Ident(s) => {
          ignore(self.bump())
          Some(s)
        }
        _ => None
      }
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')' in mapping", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      TyMapping(kty, kname, vty, vname)
    }
    KwFunction => {
      ignore(self.bump())
      let ps = self.parse_param_list()
      let mut vis = VisDefault
      let mut mutab = MutNonPayable
      while true {
        match self.cur().kind {
          KwExternal => { ignore(self.bump()); vis = VisExternal }
          KwInternal => { ignore(self.bump()); vis = VisInternal }
          KwPure => { ignore(self.bump()); mutab = MutPure }
          KwView => { ignore(self.bump()); mutab = MutView }
          KwPayable => { ignore(self.bump()); mutab = MutPayable }
          _ => break
        }
      }
      let rets = if self.cur().kind is KwReturns {
        ignore(self.bump())
        self.parse_param_list()
      } else {
        []
      }
      TyFn(ps, mutab, vis, rets)
    }
    Ident(s) => {
      ignore(self.bump())
      if is_elem_type_name(s) {
        if s == "address" && self.cur().kind is KwPayable {
          ignore(self.bump())
          TyElem("address payable")
        } else {
          TyElem(s)
        }
      } else {
        let parts = [s]
        while self.cur().kind is Dot {
          ignore(self.bump())
          parts.push(self.expect_ident())
        }
        TyUser(parts)
      }
    }
    _ => raise SolParseError("expected type name", self.cur().line, self.cur().col)
  }

  while self.cur().kind is LBracket {
    ignore(self.bump())
    let len_e : Expr? = if self.cur().kind is RBracket {
      None
    } else {
      Some(self.parse_expr(0))
    }
    if !(self.cur().kind is RBracket) {
      raise SolParseError("expected ']'", self.cur().line, self.cur().col)
    }
    ignore(self.bump())
    ty = TyArray(ty, len_e)
  }
  ty
}

///|
fn SolParser::parse_data_loc_opt(self : SolParser) -> DataLocation {
  match self.cur().kind {
    KwMemory => { ignore(self.bump()); LocMemory }
    KwStorage => { ignore(self.bump()); LocStorage }
    KwCalldata => { ignore(self.bump()); LocCalldata }
    _ => LocNone
  }
}

///|
fn SolParser::parse_param_list(self : SolParser) -> Array[ParamDecl] raise SolidityError {
  if !(self.cur().kind is LParen) {
    raise SolParseError("expected '('", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  let out : Array[ParamDecl] = []
  while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
    let ty = self.parse_type()
    let loc = self.parse_data_loc_opt()
    let name : String? = match self.cur().kind {
      Ident(s) => {
        ignore(self.bump())
        Some(s)
      }
      _ => None
    }
    out.push({ ty, loc, name })
    if self.cur().kind is Comma {
      ignore(self.bump())
    } else {
      break
    }
  }
  if !(self.cur().kind is RParen) {
    raise SolParseError("expected ')'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  out
}

///|
fn bin_prec(k : SolTokKind) -> (Int, String)? {
  match k {
    Eq | PlusEq | MinusEq | StarEq | SlashEq => Some((1, "="))
    PipePipe => Some((3, "||"))
    AmpAmp => Some((4, "&&"))
    EqEq => Some((5, "=="))
    BangEq => Some((5, "!="))
    Lt => Some((6, "<"))
    LtEq => Some((6, "<="))
    Gt => Some((6, ">"))
    GtEq => Some((6, ">="))
    Pipe => Some((7, "|"))
    Caret => Some((8, "^"))
    Amp => Some((9, "&"))
    Shl => Some((10, "<<"))
    Shr => Some((10, ">>"))
    Plus => Some((11, "+"))
    Minus => Some((11, "-"))
    Star => Some((12, "*"))
    Slash => Some((12, "/"))
    Percent => Some((12, "%"))
    StarStar => Some((13, "**"))
    _ => None
  }
}

///|
fn SolParser::parse_primary_expr(self : SolParser) -> Expr raise SolidityError {
  let t = self.cur()
  match t.kind {
    Ident(s) => {
      ignore(self.bump())
      EIdent(s)
    }
    NumLit(s) => {
      ignore(self.bump())
      let unit = match self.cur().kind {
        Ident(u) => {
          if is_unit_ident(u) {
            ignore(self.bump())
            Some(u)
          } else {
            None
          }
        }
        _ => None
      }
      ENum(s, unit)
    }
    StrLit(s) => {
      ignore(self.bump())
      EStr(s)
    }
    HexStrLit(s) => {
      ignore(self.bump())
      EHexStr(s)
    }
    KwTrue => {
      ignore(self.bump())
      EBool(true)
    }
    KwFalse => {
      ignore(self.bump())
      EBool(false)
    }
    KwNew => {
      ignore(self.bump())
      ENew(self.parse_type())
    }
    KwType => {
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' after type", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let ty = self.parse_type()
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')' after type", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      ETypeExpr(ty)
    }
    KwPayable => {
      ignore(self.bump())
      EIdent("payable")
    }
    LParen => {
      ignore(self.bump())
      if self.cur().kind is RParen {
        ignore(self.bump())
        return ETuple([])
      }
      let items : Array[Expr?] = []
      let mut is_tuple = false
      while true {
        if self.cur().kind is Comma {
          is_tuple = true
          items.push(None)
          ignore(self.bump())
          if self.cur().kind is RParen {
            break
          }
          continue
        }
        if self.cur().kind is RParen {
          break
        }
        items.push(Some(self.parse_expr(0)))
        if self.cur().kind is Comma {
          is_tuple = true
          ignore(self.bump())
        } else {
          break
        }
      }
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      if !is_tuple && items.length() == 1 {
        match items[0] {
          Some(e) => e
          None => ETuple(items)
        }
      } else {
        ETuple(items)
      }
    }
    Bang | Tilde | Minus | Plus | PlusPlus | MinusMinus => {
      let op = match t.kind {
        Bang => "!"
        Tilde => "~"
        Minus => "-"
        Plus => "+"
        PlusPlus => "++"
        _ => "--"
      }
      ignore(self.bump())
      EUnary(op, true, self.parse_expr(14))
    }
    _ => raise SolParseError("expected expression", t.line, t.col)
  }
}

///|
pub fn SolParser::parse_expr(self : SolParser, min_prec : Int) -> Expr raise SolidityError {
  let mut lhs = self.parse_primary_expr()

  // Postfix chain
  while true {
    match self.cur().kind {
      Dot => {
        ignore(self.bump())
        let field = self.expect_ident()
        lhs = EMember(lhs, field)
      }
      LBracket => {
        ignore(self.bump())
        let idx : Expr? = if self.cur().kind is RBracket {
          None
        } else {
          Some(self.parse_expr(0))
        }
        if !(self.cur().kind is RBracket) {
          raise SolParseError("expected ']'", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        lhs = EIndex(lhs, idx)
      }
      LBrace => {
        // Call options `{ value: 1 ether, gas: 50000 }` before `(`
        let saved = self.pos
        ignore(self.bump())
        if self.cur().kind is Ident(_) && self.peek_at(1) is Colon {
          let opts : Array[(String, Expr)] = []
          while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
            let k = self.expect_ident()
            if !(self.cur().kind is Colon) {
              raise SolParseError("expected ':' in call options", self.cur().line, self.cur().col)
            }
            ignore(self.bump())
            let v = self.parse_expr(0)
            opts.push((k, v))
            if self.cur().kind is Comma {
              ignore(self.bump())
            } else {
              break
            }
          }
          if !(self.cur().kind is RBrace) {
            raise SolParseError("expected '}'", self.cur().line, self.cur().col)
          }
          ignore(self.bump())
          lhs = ECallOpts(lhs, opts)
        } else {
          self.pos = saved
          break
        }
      }
      LParen => {
        ignore(self.bump())
        let args : Array[Expr] = []
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          args.push(self.parse_expr(0))
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if !(self.cur().kind is RParen) {
          raise SolParseError("expected ')'", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        lhs = ECall(lhs, args)
      }
      PlusPlus => {
        ignore(self.bump())
        lhs = EUnary("++", false, lhs)
      }
      MinusMinus => {
        ignore(self.bump())
        lhs = EUnary("--", false, lhs)
      }
      _ => break
    }
  }

  // Binary + ternary
  while true {
    if min_prec <= 2 && self.cur().kind is Question {
      ignore(self.bump())
      let t_expr = self.parse_expr(0)
      if !(self.cur().kind is Colon) {
        raise SolParseError("expected ':' in ternary", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let f_expr = self.parse_expr(2)
      lhs = ETernary(lhs, t_expr, f_expr)
      continue
    }
    match bin_prec(self.cur().kind) {
      Some((prec, op)) => {
        if prec < min_prec {
          break
        }
        ignore(self.bump())
        let next_min = if prec == 1 || prec == 13 { prec } else { prec + 1 }
        let rhs = self.parse_expr(next_min)
        lhs = EBinary(op, lhs, rhs)
      }
      None => break
    }
  }
  lhs
}

///|
fn SolParser::parse_yul_ident(self : SolParser) -> String raise SolidityError {
  let t = self.cur()
  match t.kind {
    Ident(s) => { ignore(self.bump()); s }
    KwReturn => { ignore(self.bump()); "return" }
    KwRevert => { ignore(self.bump()); "revert" }
    KwType => { ignore(self.bump()); "type" }
    _ => raise SolParseError("expected Yul identifier", t.line, t.col)
  }
}

///|
fn SolParser::parse_yul_expr(self : SolParser) -> YulExpr raise SolidityError {
  let t = self.cur()
  match t.kind {
    NumLit(s) => { ignore(self.bump()); YLit(s) }
    StrLit(s) => { ignore(self.bump()); YLit(s) }
    HexStrLit(s) => { ignore(self.bump()); YLit(s) }
    KwTrue => { ignore(self.bump()); YLit("true") }
    KwFalse => { ignore(self.bump()); YLit("false") }
    Ident(_) | KwReturn | KwRevert => {
      let name = self.parse_yul_ident()
      if self.cur().kind is LParen {
        ignore(self.bump())
        let args : Array[YulExpr] = []
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          args.push(self.parse_yul_expr())
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if !(self.cur().kind is RParen) {
          raise SolParseError("expected ')' in Yul call", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        YCall(name, args)
      } else {
        YIdent(name)
      }
    }
    _ => raise SolParseError("expected Yul expression", t.line, t.col)
  }
}

///|
fn SolParser::parse_yul_block(self : SolParser) -> YulStmt raise SolidityError {
  if !(self.cur().kind is LBrace) {
    raise SolParseError("expected '{' in Yul block", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  let stmts : Array[YulStmt] = []
  while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
    stmts.push(self.parse_yul_stmt())
  }
  if !(self.cur().kind is RBrace) {
    raise SolParseError("expected '}' in Yul block", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  YBlock(stmts)
}

///|
fn SolParser::parse_yul_stmt(self : SolParser) -> YulStmt raise SolidityError {
  match self.cur().kind {
    LBrace => self.parse_yul_block()
    KwLet => {
      ignore(self.bump())
      let names : Array[String] = []
      while true {
        names.push(self.parse_yul_ident())
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      let init : YulExpr? = if self.cur().kind is ColonEq {
        ignore(self.bump())
        Some(self.parse_yul_expr())
      } else {
        None
      }
      YLet(names, init)
    }
    KwIf => {
      ignore(self.bump())
      let cond = self.parse_yul_expr()
      YIf(cond, self.parse_yul_block())
    }
    KwSwitch => {
      ignore(self.bump())
      let expr = self.parse_yul_expr()
      let cases : Array[(YulExpr, YulStmt)] = []
      while self.cur().kind is KwCase {
        ignore(self.bump())
        let lit = self.parse_yul_expr()
        let body = self.parse_yul_block()
        cases.push((lit, body))
      }
      let def_blk : YulStmt? = if self.cur().kind is KwDefault {
        ignore(self.bump())
        Some(self.parse_yul_block())
      } else {
        None
      }
      YSwitch(expr, cases, def_blk)
    }
    KwFor => {
      ignore(self.bump())
      let init = self.parse_yul_block()
      let cond = self.parse_yul_expr()
      let post = self.parse_yul_block()
      let body = self.parse_yul_block()
      YFor(init, cond, post, body)
    }
    KwFunction => {
      ignore(self.bump())
      let fname = self.parse_yul_ident()
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' in Yul function", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let params : Array[String] = []
      while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
        params.push(self.parse_yul_ident())
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.cur().kind is RParen {
        ignore(self.bump())
      }
      let rets : Array[String] = []
      if self.cur().kind is Arrow || (self.cur().kind is Minus && self.peek_at(1) is Gt) {
        // Handle `->` as `-` `>` in Sol lexer
        if self.cur().kind is Minus {
          ignore(self.bump())
          ignore(self.bump())
        } else {
          ignore(self.bump())
        }
        while true {
          rets.push(self.parse_yul_ident())
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
      }
      YFnDef(fname, params, rets, self.parse_yul_block())
    }
    KwBreak => { ignore(self.bump()); YBreak }
    KwContinue => { ignore(self.bump()); YContinue }
    KwLeave => { ignore(self.bump()); YLeave }
    _ => {
      if self.cur().kind is Ident(_) && (self.peek_at(1) is ColonEq || self.peek_at(1) is Comma) {
        let names : Array[String] = []
        while true {
          names.push(self.parse_yul_ident())
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if !(self.cur().kind is ColonEq) {
          raise SolParseError("expected ':=' in Yul assignment", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        YAssign(names, self.parse_yul_expr())
      } else {
        YExpr(self.parse_yul_expr())
      }
    }
  }
}

///|
fn SolParser::looks_like_var_decl(self : SolParser) -> Bool {
  match self.cur().kind {
    KwMapping => true
    Ident(s) => {
      if is_elem_type_name(s) {
        // e.g. `uint256 x = ...` or `address payable p`
        match self.peek_at(1) {
          Ident(_) | KwMemory | KwStorage | KwCalldata | KwPayable | LBracket => true
          _ => false
        }
      } else {
        match self.peek_at(1) {
          KwMemory | KwStorage | KwCalldata => true
          Ident(_) => true
          _ => false
        }
      }
    }
    _ => false
  }
}

///|
fn SolParser::parse_var_decl_no_semi(self : SolParser) -> Stmt raise SolidityError {
  if self.cur().kind is LParen {
    ignore(self.bump())
    let decls : Array[ParamDecl?] = []
    while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
      if self.cur().kind is Comma {
        decls.push(None)
        ignore(self.bump())
      } else {
        let ty = self.parse_type()
        let loc = self.parse_data_loc_opt()
        let name = Some(self.expect_ident())
        decls.push(Some({ ty, loc, name }))
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
    }
    if !(self.cur().kind is RParen) {
      raise SolParseError("expected ')' in tuple var decl", self.cur().line, self.cur().col)
    }
    ignore(self.bump())
    let init = if self.cur().kind is Eq {
      ignore(self.bump())
      Some(self.parse_expr(0))
    } else {
      None
    }
    return SVarDecl(decls, init)
  }
  let ty = self.parse_type()
  let loc = self.parse_data_loc_opt()
  let name = self.expect_ident()
  let init = if self.cur().kind is Eq {
    ignore(self.bump())
    Some(self.parse_expr(0))
  } else {
    None
  }
  SVarDecl([Some({ ty, loc, name: Some(name) })], init)
}

///|
fn SolParser::parse_block(self : SolParser) -> Array[Stmt] raise SolidityError {
  if !(self.cur().kind is LBrace) {
    raise SolParseError("expected '{'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  let stmts : Array[Stmt] = []
  while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
    stmts.push(self.parse_stmt())
  }
  if !(self.cur().kind is RBrace) {
    raise SolParseError("expected '}'", self.cur().line, self.cur().col)
  }
  ignore(self.bump())
  stmts
}

///|
pub fn SolParser::parse_stmt(self : SolParser) -> Stmt raise SolidityError {
  match self.cur().kind {
    LBrace => SBlock(self.parse_block())
    KwUnchecked => {
      ignore(self.bump())
      SUnchecked(self.parse_block())
    }
    KwAssembly => {
      ignore(self.bump())
      let flags : Array[String] = []
      if self.cur().kind is LParen {
        ignore(self.bump())
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          match self.cur().kind {
            StrLit(s) => { ignore(self.bump()); flags.push(s) }
            _ => ignore(self.bump())
          }
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.cur().kind is RParen {
          ignore(self.bump())
        }
      }
      SAssembly(flags, self.parse_yul_block())
    }
    KwIf => {
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' after if", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let cond = self.parse_expr(0)
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')' after if cond", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let then_s = self.parse_stmt()
      let else_s : Stmt? = if self.cur().kind is KwElse {
        ignore(self.bump())
        Some(self.parse_stmt())
      } else {
        None
      }
      SIf(cond, then_s, else_s)
    }
    KwFor => {
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' after for", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let init : Stmt? = if self.cur().kind is Semi {
        ignore(self.bump())
        None
      } else if self.looks_like_var_decl() {
        let d = self.parse_var_decl_no_semi()
        self.expect_semi()
        Some(d)
      } else {
        let e = self.parse_expr(0)
        self.expect_semi()
        Some(SExpr(e))
      }
      let cond : Expr? = if self.cur().kind is Semi {
        ignore(self.bump())
        None
      } else {
        let c = self.parse_expr(0)
        self.expect_semi()
        Some(c)
      }
      let post : Expr? = if self.cur().kind is RParen {
        None
      } else {
        Some(self.parse_expr(0))
      }
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')' after for", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      SFor(init, cond, post, self.parse_stmt())
    }
    KwWhile => {
      ignore(self.bump())
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '('", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let cond = self.parse_expr(0)
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      SWhile(cond, self.parse_stmt())
    }
    KwReturn => {
      ignore(self.bump())
      let e : Expr? = if self.cur().kind is Semi {
        None
      } else {
        Some(self.parse_expr(0))
      }
      self.expect_semi()
      SReturn(e)
    }
    KwEmit => {
      ignore(self.bump())
      let ev_name = self.expect_ident()
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' after emit event", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let args : Array[Expr] = []
      while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
        args.push(self.parse_expr(0))
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')'", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      self.expect_semi()
      SEmit(ev_name, args)
    }
    KwRevert => {
      ignore(self.bump())
      if self.cur().kind is Semi {
        ignore(self.bump())
        return SRevert("", [])
      }
      let err_name = if self.cur().kind is LParen {
        ""
      } else {
        self.expect_ident()
      }
      let args : Array[Expr] = []
      if self.cur().kind is LParen {
        ignore(self.bump())
        while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
          args.push(self.parse_expr(0))
          if self.cur().kind is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if !(self.cur().kind is RParen) {
          raise SolParseError("expected ')'", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
      }
      self.expect_semi()
      SRevert(err_name, args)
    }
    KwTry => {
      ignore(self.bump())
      let call_e = self.parse_expr(0)
      let rets = if self.cur().kind is KwReturns {
        ignore(self.bump())
        self.parse_param_list()
      } else {
        []
      }
      let ok_body = self.parse_block()
      let catches : Array[CatchClause] = []
      while self.cur().kind is KwCatch {
        ignore(self.bump())
        let mut cname : String? = None
        let mut cparams : Array[ParamDecl] = []
        if self.cur().kind is Ident(s) {
          ignore(self.bump())
          cname = Some(s)
          cparams = self.parse_param_list()
        } else if self.cur().kind is LParen {
          cparams = self.parse_param_list()
        }
        catches.push({ err_name: cname, params: cparams, body: self.parse_block() })
      }
      STry(call_e, rets, ok_body, catches)
    }
    KwBreak => { ignore(self.bump()); self.expect_semi(); SBreak }
    KwContinue => { ignore(self.bump()); self.expect_semi(); SContinue }
    Ident("_") => {
      if self.peek_at(1) is Semi {
        ignore(self.bump())
        self.expect_semi()
        SPlaceholder
      } else {
        let e = self.parse_expr(0)
        self.expect_semi()
        SExpr(e)
      }
    }
    _ => {
      if self.looks_like_var_decl() || (self.cur().kind is LParen && self.peek_at(1) is Comma) {
        let d = self.parse_var_decl_no_semi()
        self.expect_semi()
        d
      } else {
        let e = self.parse_expr(0)
        self.expect_semi()
        SExpr(e)
      }
    }
  }
}

///|
fn SolParser::parse_contract_member(self : SolParser) -> ContractMember raise SolidityError {
  let start_line = self.cur().line
  match self.cur().kind {
    KwUsing => {
      ignore(self.bump())
      let lib_name = self.expect_ident()
      if !(self.cur().kind is KwFor) {
        raise SolParseError("expected 'for' in using", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let for_ty : TypeName? = if self.cur().kind is Star {
        ignore(self.bump())
        None
      } else {
        Some(self.parse_type())
      }
      self.expect_semi()
      CMUsing({ lib_name, for_ty })
    }
    KwStruct => {
      ignore(self.bump())
      let name = self.expect_ident()
      if !(self.cur().kind is LBrace) {
        raise SolParseError("expected '{' in struct", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let fields : Array[StructField] = []
      while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
        let ty = self.parse_type()
        let fname = self.expect_ident()
        self.expect_semi()
        fields.push({ ty, name: fname })
      }
      if !(self.cur().kind is RBrace) {
        raise SolParseError("expected '}' in struct", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      CMStruct({ name, fields })
    }
    KwEnum => {
      ignore(self.bump())
      let name = self.expect_ident()
      if !(self.cur().kind is LBrace) {
        raise SolParseError("expected '{' in enum", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let variants : Array[String] = []
      while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
        variants.push(self.expect_ident())
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if !(self.cur().kind is RBrace) {
        raise SolParseError("expected '}' in enum", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      CMEnum({ name, variants })
    }
    KwEvent => {
      ignore(self.bump())
      let name = self.expect_ident()
      if !(self.cur().kind is LParen) {
        raise SolParseError("expected '(' in event", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let params : Array[EventParamDecl] = []
      while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
        let ty = self.parse_type()
        let indexed = if self.cur().kind is KwIndexed {
          ignore(self.bump())
          true
        } else {
          false
        }
        let pname : String? = match self.cur().kind {
          Ident(s) => { ignore(self.bump()); Some(s) }
          _ => None
        }
        params.push({ ty, indexed, name: pname })
        if self.cur().kind is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if !(self.cur().kind is RParen) {
        raise SolParseError("expected ')' in event", self.cur().line, self.cur().col)
      }
      ignore(self.bump())
      let anonymous = if self.cur().kind is KwAnonymous {
        ignore(self.bump())
        true
      } else {
        false
      }
      self.expect_semi()
      CMEvent({ name, params, anonymous })
    }
    KwError => {
      ignore(self.bump())
      let name = self.expect_ident()
      let params = self.parse_param_list()
      self.expect_semi()
      CMError({ name, params })
    }
    KwModifier => {
      ignore(self.bump())
      let name = self.expect_ident()
      let params = if self.cur().kind is LParen {
        self.parse_param_list()
      } else {
        []
      }
      let mut is_virtual = false
      let mut is_override = false
      while true {
        match self.cur().kind {
          KwVirtual => { ignore(self.bump()); is_virtual = true }
          KwOverride => { ignore(self.bump()); is_override = true }
          _ => break
        }
      }
      let body = self.parse_block()
      CMModifier({ name, params, is_virtual, is_override, body, line: start_line })
    }
    KwFunction | KwConstructor | KwReceive | KwFallback => {
      let kind = match self.bump().kind {
        KwConstructor => FnConstructor
        KwReceive => FnReceive
        KwFallback => FnFallback
        _ => FnNormal
      }
      let name = match kind {
        FnNormal => self.expect_ident()
        FnConstructor => "constructor"
        FnReceive => "receive"
        FnFallback => "fallback"
      }
      let params = self.parse_param_list()
      let mut vis = VisDefault
      let mut mutability = MutNonPayable
      let mut is_virtual = false
      let mut is_override = false
      let modifiers : Array[ModifierInvoc] = []
      while !(self.cur().kind is KwReturns) && !(self.cur().kind is LBrace) && !(self.cur().kind is Semi) && !(self.cur().kind is Eof) {
        match self.cur().kind {
          KwPublic => { ignore(self.bump()); vis = VisPublic }
          KwExternal => { ignore(self.bump()); vis = VisExternal }
          KwInternal => { ignore(self.bump()); vis = VisInternal }
          KwPrivate => { ignore(self.bump()); vis = VisPrivate }
          KwPure => { ignore(self.bump()); mutability = MutPure }
          KwView => { ignore(self.bump()); mutability = MutView }
          KwPayable => { ignore(self.bump()); mutability = MutPayable }
          KwVirtual => { ignore(self.bump()); is_virtual = true }
          KwOverride => {
            ignore(self.bump())
            is_override = true
            if self.cur().kind is LParen {
              ignore(self.bump())
              while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
                ignore(self.bump())
              }
              if self.cur().kind is RParen {
                ignore(self.bump())
              }
            }
          }
          Ident(mname) => {
            ignore(self.bump())
            let margs : Array[Expr] = []
            if self.cur().kind is LParen {
              ignore(self.bump())
              while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
                margs.push(self.parse_expr(0))
                if self.cur().kind is Comma {
                  ignore(self.bump())
                } else {
                  break
                }
              }
              if !(self.cur().kind is RParen) {
                raise SolParseError("expected ')' in modifier args", self.cur().line, self.cur().col)
              }
              ignore(self.bump())
            }
            modifiers.push({ name: mname, args: margs })
          }
          _ => raise SolParseError("unexpected token in function header", self.cur().line, self.cur().col)
        }
      }
      let returns = if self.cur().kind is KwReturns {
        ignore(self.bump())
        self.parse_param_list()
      } else {
        []
      }
      let body : Array[Stmt]? = if self.cur().kind is Semi {
        ignore(self.bump())
        None
      } else {
        Some(self.parse_block())
      }
      CMFunction({
        kind,
        name,
        params,
        vis,
        mutability,
        is_virtual,
        is_override,
        modifiers,
        returns,
        body,
        line: start_line,
      })
    }
    _ => {
      let ty = self.parse_type()
      let mut vis = VisDefault
      let mut is_const = false
      let mut is_immutable = false
      let mut is_override = false
      while true {
        match self.cur().kind {
          KwPublic => { ignore(self.bump()); vis = VisPublic }
          KwInternal => { ignore(self.bump()); vis = VisInternal }
          KwPrivate => { ignore(self.bump()); vis = VisPrivate }
          KwConstant => { ignore(self.bump()); is_const = true }
          KwImmutable => { ignore(self.bump()); is_immutable = true }
          KwOverride => { ignore(self.bump()); is_override = true }
          _ => break
        }
      }
      let name = self.expect_ident()
      let init : Expr? = if self.cur().kind is Eq {
        ignore(self.bump())
        Some(self.parse_expr(0))
      } else {
        None
      }
      self.expect_semi()
      CMStateVar({ ty, vis, is_const, is_immutable, is_override, name, init, line: start_line })
    }
  }
}

///|
pub fn SolParser::parse_source_unit(self : SolParser) -> SourceUnit raise SolidityError {
  let pragmas : Array[String] = []
  let imports : Array[String] = []
  let contracts : Array[ContractDef] = []

  while !(self.cur().kind is Eof) {
    match self.cur().kind {
      KwPragma => {
        ignore(self.bump())
        let sb = StringBuilder(capacity=24)
        while !(self.cur().kind is Semi) && !(self.cur().kind is Eof) {
          match self.bump().kind {
            Ident(s) | NumLit(s) | StrLit(s) => sb.write_string(s)
            Caret => sb.write_char('^')
            Dot => sb.write_char('.')
            LtEq => sb.write_string("<=")
            GtEq => sb.write_string(">=")
            _ => sb.write_char(' ')
          }
        }
        self.expect_semi()
        pragmas.push(sb.to_string())
      }
      KwImport => {
        ignore(self.bump())
        let sb = StringBuilder(capacity=32)
        while !(self.cur().kind is Semi) && !(self.cur().kind is Eof) {
          match self.bump().kind {
            StrLit(s) | Ident(s) => sb.write_string(s)
            _ => ()
          }
        }
        self.expect_semi()
        imports.push(sb.to_string())
      }
      KwAbstract | KwContract | KwInterface | KwLibrary => {
        let kind = match self.cur().kind {
          KwAbstract => {
            ignore(self.bump())
            if !(self.cur().kind is KwContract) {
              raise SolParseError("expected 'contract' after abstract", self.cur().line, self.cur().col)
            }
            ignore(self.bump())
            CKAbstract
          }
          KwInterface => { ignore(self.bump()); CKInterface }
          KwLibrary => { ignore(self.bump()); CKLibrary }
          _ => { ignore(self.bump()); CKContract }
        }
        let name = self.expect_ident()
        let bases : Array[String] = []
        if self.cur().kind is KwIs {
          ignore(self.bump())
          while true {
            bases.push(self.expect_ident())
            if self.cur().kind is LParen {
              ignore(self.bump())
              while !(self.cur().kind is RParen) && !(self.cur().kind is Eof) {
                ignore(self.bump())
              }
              if self.cur().kind is RParen {
                ignore(self.bump())
              }
            }
            if self.cur().kind is Comma {
              ignore(self.bump())
            } else {
              break
            }
          }
        }
        if !(self.cur().kind is LBrace) {
          raise SolParseError("expected '{' in contract", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        let members : Array[ContractMember] = []
        while !(self.cur().kind is RBrace) && !(self.cur().kind is Eof) {
          members.push(self.parse_contract_member())
        }
        if !(self.cur().kind is RBrace) {
          raise SolParseError("expected '}' in contract", self.cur().line, self.cur().col)
        }
        ignore(self.bump())
        contracts.push({ kind, name, bases, members })
      }
      _ => raise SolParseError("expected top-level Solidity declaration", self.cur().line, self.cur().col)
    }
  }
  { pragmas, imports, contracts }
}
