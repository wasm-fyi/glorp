///|
pub struct RustParser {
  toks : Array[RTok]
  mut pos : Int
  mut pending_gt : Bool
}

///|
pub fn RustParser::new(toks : Array[RTok]) -> RustParser {
  { toks, pos: 0, pending_gt: false }
}

///|
fn RustParser::cur(self : RustParser) -> RTok {
  if self.pos < self.toks.length() {
    self.toks[self.pos]
  } else {
    self.toks[self.toks.length() - 1]
  }
}

///|
fn RustParser::peek_kind(self : RustParser) -> RTokKind {
  if self.pending_gt {
    return Gt
  }
  self.cur().kind
}

///|
fn RustParser::peek_at(self : RustParser, offset : Int) -> RTokKind {
  if self.pending_gt && offset == 0 {
    return Gt
  }
  let idx = self.pos + offset
  if idx < self.toks.length() {
    self.toks[idx].kind
  } else {
    Eof
  }
}

///|
fn RustParser::bump(self : RustParser) -> RTok {
  if self.pending_gt {
    self.pending_gt = false
    let t = self.cur()
    return { kind: Gt, line: t.line, col: t.col }
  }
  let t = self.cur()
  if self.pos < self.toks.length() - 1 {
    self.pos += 1
  }
  t
}

///|
fn RustParser::is_gt(self : RustParser) -> Bool {
  if self.pending_gt {
    return true
  }
  match self.peek_kind() {
    Gt | Shr => true
    _ => false
  }
}

///|
fn RustParser::eat_gt(self : RustParser) -> Unit raise RustSyntaxError {
  if self.pending_gt {
    self.pending_gt = false
    return
  }
  let t = self.cur()
  match t.kind {
    Gt => ignore(self.bump())
    Shr => {
      ignore(self.bump())
      self.pending_gt = true
    }
    _ => raise RustParseError("expected '>'", t.line, t.col)
  }
}

///|
fn RustParser::eat_lt(self : RustParser) -> Bool {
  match self.peek_kind() {
    Lt => {
      ignore(self.bump())
      true
    }
    _ => false
  }
}

///|
fn RustParser::expect_ident_name(self : RustParser) -> String raise RustSyntaxError {
  let t = self.cur()
  match t.kind {
    Ident(s) => {
      ignore(self.bump())
      s
    }
    KwSelf => {
      ignore(self.bump())
      "self"
    }
    KwSuper => {
      ignore(self.bump())
      "super"
    }
    KwCrate => {
      ignore(self.bump())
      "crate"
    }
    _ => raise RustParseError("expected identifier", t.line, t.col)
  }
}

///|
fn RustParser::parse_const_atom(self : RustParser) -> ConstExpr raise RustSyntaxError {
  let t = self.cur()
  match t.kind {
    IntLit(v) => {
      ignore(self.bump())
      ConstLit(v)
    }
    KwTrue => {
      ignore(self.bump())
      ConstBool(true)
    }
    KwFalse => {
      ignore(self.bump())
      ConstBool(false)
    }
    Minus => {
      ignore(self.bump())
      ConstNeg(self.parse_const_atom())
    }
    Ident(s) => {
      ignore(self.bump())
      ConstIdent(s)
    }
    LBrace => {
      ignore(self.bump())
      let buf = StringBuilder(capacity=32)
      let mut depth = 1
      while depth > 0 {
        let k = self.cur()
        match k.kind {
          Eof => raise RustParseError("unclosed const block", k.line, k.col)
          LBrace => {
            depth += 1
            buf.write_string("{")
            ignore(self.bump())
          }
          RBrace => {
            depth -= 1
            if depth > 0 {
              buf.write_string("}")
            }
            ignore(self.bump())
          }
          Ident(id) => {
            buf.write_string(id)
            buf.write_char(' ')
            ignore(self.bump())
          }
          IntLit(v) => {
            buf.write_string(v.to_string())
            buf.write_char(' ')
            ignore(self.bump())
          }
          Plus => {
            buf.write_char('+')
            ignore(self.bump())
          }
          Minus => {
            buf.write_char('-')
            ignore(self.bump())
          }
          Star => {
            buf.write_char('*')
            ignore(self.bump())
          }
          _ => ignore(self.bump())
        }
      }
      ConstBlock(buf.to_string())
    }
    LParen => {
      ignore(self.bump())
      let inner = self.parse_const_expr()
      match self.peek_kind() {
        RParen => ignore(self.bump())
        _ => raise RustParseError("expected ')'", self.cur().line, self.cur().col)
      }
      inner
    }
    _ => raise RustParseError("expected const expr", t.line, t.col)
  }
}

///|
pub fn RustParser::parse_const_expr(self : RustParser) -> ConstExpr raise RustSyntaxError {
  let mut lhs = self.parse_const_atom()
  while true {
    match self.peek_kind() {
      Plus => {
        ignore(self.bump())
        lhs = ConstBinOp("+", lhs, self.parse_const_atom())
      }
      Minus => {
        ignore(self.bump())
        lhs = ConstBinOp("-", lhs, self.parse_const_atom())
      }
      Star => {
        ignore(self.bump())
        lhs = ConstBinOp("*", lhs, self.parse_const_atom())
      }
      Slash => {
        ignore(self.bump())
        lhs = ConstBinOp("/", lhs, self.parse_const_atom())
      }
      Shl => {
        ignore(self.bump())
        lhs = ConstBinOp("<<", lhs, self.parse_const_atom())
      }
      _ => break
    }
  }
  lhs
}

///|
pub fn RustParser::parse_generic_params_opt(
  self : RustParser,
) -> Array[GenericParam] raise RustSyntaxError {
  let params : Array[GenericParam] = []
  if !self.eat_lt() {
    return params
  }
  while !self.is_gt() {
    match self.peek_kind() {
      Lifetime(lname) => {
        ignore(self.bump())
        let bounds : Array[Lifetime] = []
        match self.peek_kind() {
          Colon => {
            ignore(self.bump())
            while true {
              match self.peek_kind() {
                Lifetime(b) => {
                  ignore(self.bump())
                  bounds.push({ name: b })
                  match self.peek_kind() {
                    Plus => ignore(self.bump())
                    _ => break
                  }
                }
                _ => break
              }
            }
          }
          _ => ()
        }
        params.push(LifetimeParam({ name: lname }, bounds))
      }
      KwConst => {
        ignore(self.bump())
        let name = self.expect_ident_name()
        match self.peek_kind() {
          Colon => ignore(self.bump())
          _ => raise RustParseError("expected ':' in const generic", self.cur().line, self.cur().col)
        }
        let ty = self.parse_type()
        let def_val = match self.peek_kind() {
          Eq => {
            ignore(self.bump())
            Some(self.parse_const_expr())
          }
          _ => None
        }
        params.push(ConstParam(name, ty, def_val))
      }
      _ => {
        let name = self.expect_ident_name()
        let bounds = match self.peek_kind() {
          Colon => {
            ignore(self.bump())
            self.parse_bounds()
          }
          _ => []
        }
        let def_ty = match self.peek_kind() {
          Eq => {
            ignore(self.bump())
            Some(self.parse_type())
          }
          _ => None
        }
        params.push(TypeParam(name, bounds, def_ty))
      }
    }
    match self.peek_kind() {
      Comma => ignore(self.bump())
      _ => break
    }
  }
  self.eat_gt()
  params
}

///|
fn RustParser::parse_hrtb_opt(self : RustParser) -> Array[GenericParam] raise RustSyntaxError {
  match self.peek_kind() {
    KwFor => {
      ignore(self.bump())
      self.parse_generic_params_opt()
    }
    _ => []
  }
}

///|
pub fn RustParser::parse_bounds(self : RustParser) -> Array[TypeParamBound] raise RustSyntaxError {
  let bounds : Array[TypeParamBound] = []
  while true {
    match self.peek_kind() {
      Lifetime(lname) => {
        ignore(self.bump())
        bounds.push(LifetimeBound({ name: lname }))
      }
      KwUse => {
        ignore(self.bump())
        let captured : Array[String] = []
        if self.eat_lt() {
          while !self.is_gt() {
            match self.peek_kind() {
              Lifetime(l) => {
                ignore(self.bump())
                captured.push("'" + l)
              }
              _ => captured.push(self.expect_ident_name())
            }
            match self.peek_kind() {
              Comma => ignore(self.bump())
              _ => break
            }
          }
          self.eat_gt()
        }
        bounds.push(UseBound(captured))
      }
      Question => {
        ignore(self.bump())
        let b_lt = self.parse_hrtb_opt()
        let p = self.parse_type_path()
        bounds.push(TraitBound({ bound_lifetimes: b_lt, path: p }, BoundMaybe))
      }
      Tilde => {
        ignore(self.bump())
        match self.peek_kind() {
          KwConst => ignore(self.bump())
          _ => ()
        }
        let b_lt = self.parse_hrtb_opt()
        let p = self.parse_type_path()
        bounds.push(TraitBound({ bound_lifetimes: b_lt, path: p }, BoundMaybeConst))
      }
      KwFor | Ident(_) | ColonColon | KwSelf | KwSuper | KwCrate => {
        let b_lt = self.parse_hrtb_opt()
        let p = self.parse_type_path()
        bounds.push(TraitBound({ bound_lifetimes: b_lt, path: p }, BoundNone))
      }
      LParen => {
        ignore(self.bump())
        let inner = self.parse_bounds()
        match self.peek_kind() {
          RParen => ignore(self.bump())
          _ => raise RustParseError("expected ')'", self.cur().line, self.cur().col)
        }
        for b in inner {
          bounds.push(b)
        }
      }
      _ => break
    }
    match self.peek_kind() {
      Plus => ignore(self.bump())
      _ => break
    }
  }
  bounds
}

///|
fn RustParser::parse_angle_args(
  self : RustParser,
  turbofish : Bool,
) -> PathArguments raise RustSyntaxError {
  ignore(self.eat_lt())
  let args : Array[GenericArg] = []
  while !self.is_gt() {
    match self.peek_kind() {
      Lifetime(lname) => {
        ignore(self.bump())
        args.push(ArgLifetime({ name: lname }))
      }
      IntLit(_) | KwTrue | KwFalse | LBrace | Minus => {
        args.push(ArgConst(self.parse_const_expr()))
      }
      Ident(name) => {
        // Check for AssocType `Item = Ty` or `Item<Args> = Ty` or `Item: Bounds` or `AssocConst = Expr`
        let next = self.peek_at(1)
        match next {
          Eq => {
            ignore(self.bump())
            ignore(self.bump()) // =
            match self.peek_kind() {
              IntLit(_) | KwTrue | KwFalse | LBrace =>
                args.push(ArgAssocConst(name, self.parse_const_expr()))
              _ => args.push(ArgAssocType(name, [], self.parse_type()))
            }
          }
          Colon => {
            ignore(self.bump())
            ignore(self.bump()) // :
            let bs = self.parse_bounds()
            args.push(ArgConstraint(name, [], bs))
          }
          _ => args.push(ArgType(self.parse_type()))
        }
      }
      _ => args.push(ArgType(self.parse_type()))
    }
    match self.peek_kind() {
      Comma => ignore(self.bump())
      _ => break
    }
  }
  self.eat_gt()
  AngleBracketed(turbofish, args)
}

///|
fn RustParser::parse_path_segment(
  self : RustParser,
  allow_paren_fn : Bool,
  expr_turbofish : Bool,
) -> PathSegment raise RustSyntaxError {
  let ident = self.expect_ident_name()
  let args = match self.peek_kind() {
    ColonColon => {
      if self.peek_at(1) is Lt {
        ignore(self.bump()) // consume ::
        self.parse_angle_args(true)
      } else {
        NoArgs
      }
    }
    Lt => {
      if expr_turbofish {
        NoArgs
      } else {
        self.parse_angle_args(false)
      }
    }
    LParen => {
      if allow_paren_fn {
        ignore(self.bump())
        let inputs : Array[RustType] = []
        while !(self.peek_kind() is RParen) {
          inputs.push(self.parse_type())
          match self.peek_kind() {
            Comma => ignore(self.bump())
            _ => break
          }
        }
        match self.peek_kind() {
          RParen => ignore(self.bump())
          _ => raise RustParseError("expected ')' in Fn args", self.cur().line, self.cur().col)
        }
        let ret = match self.peek_kind() {
          Arrow => {
            ignore(self.bump())
            Some(self.parse_type())
          }
          _ => None
        }
        Parenthesized(inputs, ret)
      } else {
        NoArgs
      }
    }
    _ => NoArgs
  }
  { ident, args }
}

///|
pub fn RustParser::parse_type_path(self : RustParser) -> TypePath raise RustSyntaxError {
  let leading = match self.peek_kind() {
    ColonColon => {
      ignore(self.bump())
      true
    }
    _ => false
  }
  let segs : Array[PathSegment] = []
  segs.push(self.parse_path_segment(true, false))
  while self.peek_kind() is ColonColon {
    ignore(self.bump())
    segs.push(self.parse_path_segment(true, false))
  }
  { leading_colon: leading, segments: segs }
}

///|
pub fn RustParser::parse_qself_path(self : RustParser) -> QSelfPath raise RustSyntaxError {
  match self.peek_kind() {
    Lt => ignore(self.bump())
    _ => raise RustParseError("expected '<'", self.cur().line, self.cur().col)
  }
  let self_ty = self.parse_type()
  let trait_path = match self.peek_kind() {
    KwAs => {
      ignore(self.bump())
      Some(self.parse_type_path())
    }
    _ => None
  }
  self.eat_gt()
  let segs : Array[PathSegment] = []
  while self.peek_kind() is ColonColon {
    ignore(self.bump())
    segs.push(self.parse_path_segment(true, false))
  }
  { self_ty, trait_path, segments: segs }
}

///|
pub fn RustParser::parse_type(self : RustParser) -> RustType raise RustSyntaxError {
  let t = self.cur()
  match t.kind {
    Underscore => {
      ignore(self.bump())
      TyInfer
    }
    Bang => {
      ignore(self.bump())
      TyNever
    }
    Amp => {
      ignore(self.bump())
      let lt = match self.peek_kind() {
        Lifetime(l) => {
          ignore(self.bump())
          Some({ name: l })
        }
        _ => None
      }
      let m = match self.peek_kind() {
        KwMut => {
          ignore(self.bump())
          Mut
        }
        _ => NotMut
      }
      TyRef(lt, m, self.parse_type())
    }
    Star => {
      ignore(self.bump())
      let m = match self.peek_kind() {
        KwMut => {
          ignore(self.bump())
          Mut
        }
        KwConst => {
          ignore(self.bump())
          NotMut
        }
        _ => raise RustParseError("expected mut or const after '*'", self.cur().line, self.cur().col)
      }
      TyPtr(m, self.parse_type())
    }
    LBracket => {
      ignore(self.bump())
      let elem = self.parse_type()
      let res = match self.peek_kind() {
        Semi => {
          ignore(self.bump())
          let len_expr = self.parse_const_expr()
          TyArray(elem, len_expr)
        }
        _ => TySlice(elem)
      }
      match self.peek_kind() {
        RBracket => ignore(self.bump())
        _ => raise RustParseError("expected ']'", self.cur().line, self.cur().col)
      }
      res
    }
    LParen => {
      ignore(self.bump())
      if self.peek_kind() is RParen {
        ignore(self.bump())
        return TyTuple([])
      }
      let first = self.parse_type()
      if self.peek_kind() is Comma {
        let elems : Array[RustType] = [first]
        while self.peek_kind() is Comma {
          ignore(self.bump())
          if self.peek_kind() is RParen {
            break
          }
          elems.push(self.parse_type())
        }
        match self.peek_kind() {
          RParen => ignore(self.bump())
          _ => raise RustParseError("expected ')'", self.cur().line, self.cur().col)
        }
        TyTuple(elems)
      } else {
        match self.peek_kind() {
          RParen => ignore(self.bump())
          _ => raise RustParseError("expected ')'", self.cur().line, self.cur().col)
        }
        TyParen(first)
      }
    }
    Lt => TyQSelf(self.parse_qself_path())
    KwImpl => {
      ignore(self.bump())
      TyImplTrait(self.parse_bounds())
    }
    KwDyn => {
      ignore(self.bump())
      TyDynTrait(self.parse_bounds())
    }
    KwFor | KwUnsafe | KwExtern | KwFn => {
      let hrtb = self.parse_hrtb_opt()
      if self.peek_kind() is KwUnsafe {
        ignore(self.bump())
      }
      if self.peek_kind() is KwExtern {
        ignore(self.bump())
        if self.peek_kind() is StrLit(_) {
          ignore(self.bump())
        }
      }
      match self.peek_kind() {
        KwFn => ignore(self.bump())
        _ => raise RustParseError("expected 'fn'", self.cur().line, self.cur().col)
      }
      match self.peek_kind() {
        LParen => ignore(self.bump())
        _ => raise RustParseError("expected '('", self.cur().line, self.cur().col)
      }
      let params : Array[RustType] = []
      let mut variadic = false
      while !(self.peek_kind() is RParen) {
        if self.peek_kind() is DotDotDot {
          ignore(self.bump())
          variadic = true
          break
        }
        // Optional `name: Type` in fn ptr
        let saved = self.pos
        let mut is_named = false
        match self.peek_kind() {
          Ident(_) | Underscore => {
            if self.peek_at(1) is Colon {
              is_named = true
            }
          }
          _ => ()
        }
        if is_named {
          ignore(self.bump())
          ignore(self.bump())
        } else {
          self.pos = saved
        }
        params.push(self.parse_type())
        match self.peek_kind() {
          Comma => ignore(self.bump())
          _ => break
        }
      }
      match self.peek_kind() {
        RParen => ignore(self.bump())
        _ => raise RustParseError("expected ')'", self.cur().line, self.cur().col)
      }
      let ret = match self.peek_kind() {
        Arrow => {
          ignore(self.bump())
          Some(self.parse_type())
        }
        _ => None
      }
      TyFnPtr(hrtb, params, variadic, ret)
    }
    _ => {
      let path = self.parse_type_path()
      if self.peek_kind() is Bang {
        ignore(self.bump())
        let body = StringBuilder(capacity=32)
        if self.peek_kind() is LParen || self.peek_kind() is LBracket || self.peek_kind() is LBrace {
          let close = match self.peek_kind() {
            LParen => RParen
            LBracket => RBracket
            _ => RBrace
          }
          ignore(self.bump())
          let mut depth = 1
          while depth > 0 && !(self.peek_kind() is Eof) {
            let k = self.bump().kind
            match (k, close) {
              (RParen, RParen) | (RBracket, RBracket) | (RBrace, RBrace) =>
                depth -= 1
              (LParen, RParen) | (LBracket, RBracket) | (LBrace, RBrace) => {
                depth += 1
                body.write_char('(')
              }
              (Ident(s), _) => {
                body.write_string(s)
                body.write_char(' ')
              }
              _ => body.write_char('_')
            }
          }
        }
        TyMacro(path, body.to_string())
      } else {
        TyPath(path)
      }
    }
  }
}

///|
pub fn RustParser::parse_where_clause_opt(
  self : RustParser,
) -> Array[WherePredicate] raise RustSyntaxError {
  let preds : Array[WherePredicate] = []
  if !(self.peek_kind() is KwWhere) {
    return preds
  }
  ignore(self.bump())
  while !(self.peek_kind() is LBrace) && !(self.peek_kind() is Semi) && !(self.peek_kind() is Eq) && !(self.peek_kind() is Eof) {
    match self.peek_kind() {
      Lifetime(lname) => {
        if self.peek_at(1) is Colon {
          ignore(self.bump())
          ignore(self.bump())
          let bounds : Array[Lifetime] = []
          while self.peek_kind() is Lifetime(_) {
            match self.bump().kind {
              Lifetime(b) => bounds.push({ name: b })
              _ => ()
            }
            if self.peek_kind() is Plus {
              ignore(self.bump())
            } else {
              break
            }
          }
          preds.push(LifetimePredicate({ name: lname }, bounds))
        } else {
          break
        }
      }
      _ => {
        let hrtb = self.parse_hrtb_opt()
        let ty = self.parse_type()
        match self.peek_kind() {
          Colon => ignore(self.bump())
          _ => raise RustParseError("expected ':' in where predicate", self.cur().line, self.cur().col)
        }
        let bounds = self.parse_bounds()
        preds.push(BoundPredicate(hrtb, ty, bounds))
      }
    }
    match self.peek_kind() {
      Comma => ignore(self.bump())
      _ => break
    }
  }
  preds
}

///|
pub fn RustParser::parse_expr(self : RustParser) -> ExprNode raise RustSyntaxError {
  let mut base : ExprNode = match self.peek_kind() {
    Lt => ExprQSelf(self.parse_qself_path())
    StrLit(s) => {
      ignore(self.bump())
      ExprLit(s)
    }
    IntLit(v) => {
      ignore(self.bump())
      ExprLit(v.to_string())
    }
    Pipe => {
      ignore(self.bump())
      let args : Array[String] = []
      while !(self.peek_kind() is Pipe) && !(self.peek_kind() is Eof) {
        args.push(self.expect_ident_name())
        if self.peek_kind() is Colon {
          ignore(self.bump())
          ignore(self.parse_type())
        }
        if self.peek_kind() is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.peek_kind() is Pipe {
        ignore(self.bump())
      }
      ExprClosure(args, self.parse_expr())
    }
    LParen => {
      ignore(self.bump())
      let items : Array[ExprNode] = []
      while !(self.peek_kind() is RParen) && !(self.peek_kind() is Eof) {
        items.push(self.parse_expr())
        if self.peek_kind() is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.peek_kind() is RParen {
        ignore(self.bump())
      }
      ExprTuple(items)
    }
    _ => {
      let leading = if self.peek_kind() is ColonColon {
        ignore(self.bump())
        true
      } else {
        false
      }
      let segs : Array[PathSegment] = []
      segs.push(self.parse_path_segment(false, true))
      while self.peek_kind() is ColonColon {
        ignore(self.bump())
        segs.push(self.parse_path_segment(false, true))
      }
      ExprPath({ leading_colon: leading, segments: segs })
    }
  }

  while true {
    match self.peek_kind() {
      Dot => {
        ignore(self.bump())
        let seg = self.parse_path_segment(false, true)
        if self.peek_kind() is LParen {
          ignore(self.bump())
          let call_args : Array[ExprNode] = []
          while !(self.peek_kind() is RParen) && !(self.peek_kind() is Eof) {
            call_args.push(self.parse_expr())
            if self.peek_kind() is Comma {
              ignore(self.bump())
            } else {
              break
            }
          }
          if self.peek_kind() is RParen {
            ignore(self.bump())
          }
          base = ExprMethodCall(base, seg, call_args)
        } else {
          base = ExprField(base, seg.ident)
        }
      }
      LParen => {
        ignore(self.bump())
        let call_args : Array[ExprNode] = []
        while !(self.peek_kind() is RParen) && !(self.peek_kind() is Eof) {
          call_args.push(self.parse_expr())
          if self.peek_kind() is Comma {
            ignore(self.bump())
          } else {
            break
          }
        }
        if self.peek_kind() is RParen {
          ignore(self.bump())
        }
        base = ExprCall(base, call_args)
      }
      _ => break
    }
  }
  base
}

///|
pub fn RustParser::parse_item(self : RustParser) -> RustItem raise RustSyntaxError {
  match self.peek_kind() {
    KwFn => {
      ignore(self.bump())
      let name = self.expect_ident_name()
      let gens = self.parse_generic_params_opt()
      match self.peek_kind() {
        LParen => ignore(self.bump())
        _ => raise RustParseError("expected '('", self.cur().line, self.cur().col)
      }
      let params : Array[FnParamDecl] = []
      while !(self.peek_kind() is RParen) && !(self.peek_kind() is Eof) {
        if self.peek_kind() is Amp || self.peek_kind() is KwSelf {
          // &self / &mut self / self
          let ty = if self.peek_kind() is KwSelf {
            ignore(self.bump())
            TyPath({ leading_colon: false, segments: [{ ident: "Self", args: NoArgs }] })
          } else {
            self.parse_type()
          }
          params.push({ name: "self", ty })
        } else {
          let pname = if self.peek_kind() is Underscore {
            ignore(self.bump())
            "_"
          } else {
            self.expect_ident_name()
          }
          if self.peek_kind() is Colon {
            ignore(self.bump())
          }
          let pty = self.parse_type()
          params.push({ name: pname, ty: pty })
        }
        if self.peek_kind() is Comma {
          ignore(self.bump())
        } else {
          break
        }
      }
      if self.peek_kind() is RParen {
        ignore(self.bump())
      }
      let ret = if self.peek_kind() is Arrow {
        ignore(self.bump())
        Some(self.parse_type())
      } else {
        None
      }
      let wh = self.parse_where_clause_opt()
      if self.peek_kind() is Semi {
        ignore(self.bump())
      } else if self.peek_kind() is LBrace {
        ignore(self.bump())
        let mut depth = 1
        while depth > 0 && !(self.peek_kind() is Eof) {
          match self.bump().kind {
            LBrace => depth += 1
            RBrace => depth -= 1
            _ => ()
          }
        }
      }
      ItemFn(name, gens, params, ret, wh)
    }
    KwType => {
      ignore(self.bump())
      let name = self.expect_ident_name()
      let gens = self.parse_generic_params_opt()
      let _assoc_bounds = if self.peek_kind() is Colon {
        ignore(self.bump())
        self.parse_bounds()
      } else {
        []
      }
      let wh1 = self.parse_where_clause_opt()
      let ty = if self.peek_kind() is Eq {
        ignore(self.bump())
        self.parse_type()
      } else {
        TyInfer
      }
      let wh2 = self.parse_where_clause_opt()
      for p in wh2 {
        wh1.push(p)
      }
      if self.peek_kind() is Semi {
        ignore(self.bump())
      }
      ItemTypeAlias(name, gens, wh1, ty)
    }
    KwImpl => {
      ignore(self.bump())
      let gens = self.parse_generic_params_opt()
      let first_ty = self.parse_type()
      let (trait_p, self_ty) = if self.peek_kind() is KwFor {
        ignore(self.bump())
        let tp = match first_ty {
          TyPath(p) => Some(p)
          _ => None
        }
        (tp, self.parse_type())
      } else {
        (None, first_ty)
      }
      let wh = self.parse_where_clause_opt()
      let sub_items : Array[RustItem] = []
      if self.peek_kind() is LBrace {
        ignore(self.bump())
        while !(self.peek_kind() is RBrace) && !(self.peek_kind() is Eof) {
          sub_items.push(self.parse_item())
        }
        if self.peek_kind() is RBrace {
          ignore(self.bump())
        }
      }
      ItemImpl(gens, trait_p, self_ty, wh, sub_items)
    }
    KwTrait => {
      ignore(self.bump())
      let name = self.expect_ident_name()
      let gens = self.parse_generic_params_opt()
      let super_b = if self.peek_kind() is Colon {
        ignore(self.bump())
        self.parse_bounds()
      } else {
        []
      }
      let wh = self.parse_where_clause_opt()
      let sub_items : Array[RustItem] = []
      if self.peek_kind() is LBrace {
        ignore(self.bump())
        while !(self.peek_kind() is RBrace) && !(self.peek_kind() is Eof) {
          sub_items.push(self.parse_item())
        }
        if self.peek_kind() is RBrace {
          ignore(self.bump())
        }
      }
      ItemTrait(name, gens, super_b, wh, sub_items)
    }
    _ => {
      let e = self.parse_expr()
      if self.peek_kind() is Semi {
        ignore(self.bump())
      }
      ItemExpr(e)
    }
  }
}
