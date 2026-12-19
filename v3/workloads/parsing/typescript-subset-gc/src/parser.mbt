///|
/// Recursive-descent + Pratt expression parser for the TypeScript subset.
/// Handles nested generic closing `>>`, speculative lookahead for arrow functions
/// and generic calls, and raises TsError::ParseError on malformed syntax.
priv struct Parser {
  tokens : Array[Token]
  mut pos : Int
  // When splitting a `>>` token while closing nested generics (e.g. `Array<Promise<T>>`),
  // track a pending synthetic `>` token.
  mut pending_gt : Bool
}

///|
fn Parser::new(tokens : Array[Token]) -> Parser {
  { tokens, pos: 0, pending_gt: false }
}

///|
fn Parser::peek(self : Parser) -> Token {
  if self.pending_gt {
    let cur = self.tokens[self.pos]
    return { kind: Gt, line: cur.line, col: cur.col }
  }
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::peek_at(self : Parser, offset : Int) -> Token {
  let idx = self.pos + offset
  if idx < self.tokens.length() {
    self.tokens[idx]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> Token {
  if self.pending_gt {
    self.pending_gt = false
    let cur = self.tokens[self.pos]
    return { kind: Gt, line: cur.line, col: cur.col }
  }
  let tok = self.peek()
  if self.pos + 1 < self.tokens.length() {
    self.pos += 1
  }
  tok
}

///|
fn Parser::save(self : Parser) -> (Int, Bool) {
  (self.pos, self.pending_gt)
}

///|
fn Parser::restore(self : Parser, state : (Int, Bool)) -> Unit {
  self.pos = state.0
  self.pending_gt = state.1
}

///|
fn Parser::err(self : Parser, msg : String) -> TsError {
  let t = self.peek()
  ParseError(msg, t.line, t.col)
}

///|
fn Parser::eat_semi(self : Parser) -> Unit {
  match self.peek().kind {
    Semi => { let _ = self.advance() }
    _ => ()
  }
}

///|
fn Parser::expect_gt_type(self : Parser) -> Unit raise TsError {
  if self.pending_gt {
    self.pending_gt = false
    return
  }
  match self.peek().kind {
    Gt => { let _ = self.advance() }
    Shr => {
      let _ = self.advance()
      self.pending_gt = true
    }
    _ => raise self.err("expected '>' to close generic arguments")
  }
}

///|
fn Parser::expect_ident_or_kw_name(self : Parser) -> String raise TsError {
  let tok = self.advance()
  match tok.kind {
    Ident(s) => s
    KwType => "type"
    KwFrom => "from"
    KwOf => "of"
    KwAsync => "async"
    KwReadonly => "readonly"
    KwString => "string"
    KwNumber => "number"
    KwBoolean => "boolean"
    KwKeyof => "keyof"
    KwAs => "as"
    KwIn => "in"
    _ => raise ParseError("expected identifier", tok.line, tok.col)
  }
}

///|
fn Parser::parse_type_params(self : Parser) -> Array[TypeParam] raise TsError {
  let params : Array[TypeParam] = []
  match self.peek().kind {
    Lt => { let _ = self.advance() }
    _ => return params
  }
  while true {
    match self.peek().kind {
      Gt | Shr => {
        self.expect_gt_type()
        break
      }
      Eof => raise self.err("unterminated type parameter list")
      _ => ()
    }
    let name = self.expect_ident_or_kw_name()
    let constraint : TypeExpr? = match self.peek().kind {
      KwExtends => {
        let _ = self.advance()
        Some(self.parse_type_expr())
      }
      _ => None
    }
    let default_ty : TypeExpr? = match self.peek().kind {
      Eq => {
        let _ = self.advance()
        Some(self.parse_type_expr())
      }
      _ => None
    }
    params.push({ name, constraint, default_ty })
    match self.peek().kind {
      Comma => { let _ = self.advance() }
      Gt | Shr => {
        self.expect_gt_type()
        break
      }
      _ => raise self.err("expected ',' or '>' in type parameters")
    }
  }
  params
}

///|
fn Parser::parse_type_args(self : Parser) -> Array[TypeExpr] raise TsError {
  let args : Array[TypeExpr] = []
  match self.peek().kind {
    Lt => { let _ = self.advance() }
    _ => return args
  }
  while true {
    match self.peek().kind {
      Gt | Shr => {
        self.expect_gt_type()
        break
      }
      Eof => raise self.err("unterminated generic type arguments")
      _ => ()
    }
    args.push(self.parse_type_expr())
    match self.peek().kind {
      Comma => { let _ = self.advance() }
      Gt | Shr => {
        self.expect_gt_type()
        break
      }
      _ => raise self.err("expected ',' or '>' in generic type arguments")
    }
  }
  args
}

///|
fn Parser::parse_type_expr(self : Parser) -> TypeExpr raise TsError {
  let check_ty = self.parse_union_type()
  // Conditional type: CheckType extends ExtendsType ? TrueType : FalseType
  match self.peek().kind {
    KwExtends => {
      let _ = self.advance()
      let ext_ty = self.parse_union_type()
      match self.peek().kind {
        Question => { let _ = self.advance() }
        _ => raise self.err("expected '?' in conditional type")
      }
      let true_ty = self.parse_type_expr()
      match self.peek().kind {
        Colon => { let _ = self.advance() }
        _ => raise self.err("expected ':' in conditional type")
      }
      let false_ty = self.parse_type_expr()
      ConditionalType(check_ty, ext_ty, true_ty, false_ty)
    }
    _ => check_ty
  }
}

///|
fn Parser::parse_union_type(self : Parser) -> TypeExpr raise TsError {
  // Optional leading '|'
  match self.peek().kind {
    Pipe => { let _ = self.advance() }
    _ => ()
  }
  let first = self.parse_intersection_type()
  match self.peek().kind {
    Pipe => {
      let items : Array[TypeExpr] = [first]
      while true {
        match self.peek().kind {
          Pipe => {
            let _ = self.advance()
            items.push(self.parse_intersection_type())
          }
          _ => break
        }
      }
      Union(items)
    }
    _ => first
  }
}

///|
fn Parser::parse_intersection_type(self : Parser) -> TypeExpr raise TsError {
  // Optional leading '&'
  match self.peek().kind {
    Amp => { let _ = self.advance() }
    _ => ()
  }
  let first = self.parse_prefix_type()
  match self.peek().kind {
    Amp => {
      let items : Array[TypeExpr] = [first]
      while true {
        match self.peek().kind {
          Amp => {
            let _ = self.advance()
            items.push(self.parse_prefix_type())
          }
          _ => break
        }
      }
      Intersection(items)
    }
    _ => first
  }
}

///|
fn Parser::parse_prefix_type(self : Parser) -> TypeExpr raise TsError {
  match self.peek().kind {
    KwKeyof => {
      let _ = self.advance()
      KeyOf(self.parse_prefix_type())
    }
    KwReadonly => {
      let _ = self.advance()
      ReadonlyType(self.parse_prefix_type())
    }
    KwInfer => {
      let _ = self.advance()
      InferType(self.expect_ident_or_kw_name())
    }
    _ => self.parse_postfix_type()
  }
}

///|
fn Parser::parse_postfix_type(self : Parser) -> TypeExpr raise TsError {
  let mut ty = self.parse_primary_type()
  while true {
    match self.peek().kind {
      LBracket => {
        let saved = self.save()
        let _ = self.advance()
        match self.peek().kind {
          RBracket => {
            let _ = self.advance()
            ty = ArrayType(ty)
          }
          _ => {
            self.restore(saved)
            break
          }
        }
      }
      _ => break
    }
  }
  ty
}

///|
fn Parser::try_parse_fn_type(self : Parser) -> TypeExpr? {
  let saved = self.save()
  let res : TypeExpr? = try {
    let tparams = match self.peek().kind {
      Lt => self.parse_type_params()
      _ => []
    }
    match self.peek().kind {
      LParen => { let _ = self.advance() }
      _ => {
        self.restore(saved)
        return None
      }
    }
    let params : Array[Param] = []
    while true {
      match self.peek().kind {
        RParen => {
          let _ = self.advance()
          break
        }
        _ => ()
      }
      let is_rest = match self.peek().kind {
        Spread => {
          let _ = self.advance()
          true
        }
        _ => false
      }
      let pname = self.expect_ident_or_kw_name()
      let optional = match self.peek().kind {
        Question => {
          let _ = self.advance()
          true
        }
        _ => false
      }
      let pty : TypeExpr? = match self.peek().kind {
        Colon => {
          let _ = self.advance()
          Some(self.parse_type_expr())
        }
        _ => None
      }
      params.push({ name: pname, optional, is_rest, ty: pty, default_val: None })
      match self.peek().kind {
        Comma => { let _ = self.advance() }
        RParen => {
          let _ = self.advance()
          break
        }
        _ => {
          self.restore(saved)
          return None
        }
      }
    }
    match self.peek().kind {
      Arrow => {
        let _ = self.advance()
        let ret = self.parse_type_expr()
        Some(FnType(tparams, params, ret))
      }
      _ => {
        self.restore(saved)
        None
      }
    }
  } catch {
    _ => {
      self.restore(saved)
      None
    }
  }
  res
}

///|
fn Parser::parse_prop_sigs(self : Parser) -> Array[PropSig] raise TsError {
  match self.peek().kind {
    LBrace => { let _ = self.advance() }
    _ => raise self.err("expected '{' for object/interface body")
  }
  let props : Array[PropSig] = []
  while true {
    match self.peek().kind {
      RBrace => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated object/interface type body")
      Semi | Comma => {
        let _ = self.advance()
        continue
      }
      _ => ()
    }
    let is_readonly = match self.peek().kind {
      KwReadonly => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    // Index signature: [key: string]: ValueType
    match self.peek().kind {
      LBracket => {
        let _ = self.advance()
        let key_name = self.expect_ident_or_kw_name()
        match self.peek().kind {
          Colon => { let _ = self.advance() }
          _ => raise self.err("expected ':' in index signature")
        }
        let _key_ty = self.parse_type_expr()
        match self.peek().kind {
          RBracket => { let _ = self.advance() }
          _ => raise self.err("expected ']' in index signature")
        }
        match self.peek().kind {
          Colon => { let _ = self.advance() }
          _ => raise self.err("expected ':' after index signature")
        }
        let val_ty = self.parse_type_expr()
        props.push({
          name: "[" + key_name + "]",
          optional: false,
          is_readonly,
          is_method: false,
          type_params: [],
          params: [],
          ty: val_ty,
        })
        continue
      }
      _ => ()
    }

    let name = self.expect_ident_or_kw_name()
    let optional = match self.peek().kind {
      Question => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    // Method signature: name<T>(a: A): Ret
    match self.peek().kind {
      Lt | LParen => {
        let tparams = self.parse_type_params()
        let params = self.parse_param_list()
        let ret_ty = match self.peek().kind {
          Colon => {
            let _ = self.advance()
            self.parse_type_expr()
          }
          _ => PrimType(TVoid)
        }
        props.push({
          name,
          optional,
          is_readonly,
          is_method: true,
          type_params: tparams,
          params,
          ty: ret_ty,
        })
      }
      Colon => {
        let _ = self.advance()
        let pty = self.parse_type_expr()
        props.push({
          name,
          optional,
          is_readonly,
          is_method: false,
          type_params: [],
          params: [],
          ty: pty,
        })
      }
      _ => raise self.err("expected ':' or '(' in property signature")
    }
  }
  props
}

///|
fn Parser::parse_primary_type(self : Parser) -> TypeExpr raise TsError {
  // Speculative function type: `(...) => R` or `<T>(...) => R`
  match self.peek().kind {
    LParen | Lt =>
      match self.try_parse_fn_type() {
        Some(ft) => return ft
        None => ()
      }
    _ => ()
  }

  let tok = self.peek()
  match tok.kind {
    KwString => { let _ = self.advance(); PrimType(TString) }
    KwNumber => { let _ = self.advance(); PrimType(TNumber) }
    KwBoolean => { let _ = self.advance(); PrimType(TBoolean) }
    KwVoid => { let _ = self.advance(); PrimType(TVoid) }
    KwNull => { let _ = self.advance(); PrimType(TNull) }
    KwUndefined => { let _ = self.advance(); PrimType(TUndefined) }
    KwNever => { let _ = self.advance(); PrimType(TNever) }
    KwUnknown => { let _ = self.advance(); PrimType(TUnknown) }
    KwAny => { let _ = self.advance(); PrimType(TAny) }
    KwBigInt => { let _ = self.advance(); PrimType(TBigInt) }
    StrLit(s) => { let _ = self.advance(); LiteralType(LitStr(s)) }
    IntLit(v) => { let _ = self.advance(); LiteralType(LitNum(v)) }
    KwTrue => { let _ = self.advance(); LiteralType(LitBool(true)) }
    KwFalse => { let _ = self.advance(); LiteralType(LitBool(false)) }
    LParen => {
      let _ = self.advance()
      let inner = self.parse_type_expr()
      match self.peek().kind {
        RParen => { let _ = self.advance() }
        _ => raise self.err("expected ')' after parenthesized type")
      }
      inner
    }
    LBracket => {
      let _ = self.advance()
      let elems : Array[TypeExpr] = []
      while true {
        match self.peek().kind {
          RBracket => {
            let _ = self.advance()
            break
          }
          Eof => raise self.err("unterminated tuple type")
          _ => ()
        }
        elems.push(self.parse_type_expr())
        match self.peek().kind {
          Comma => { let _ = self.advance() }
          RBracket => {
            let _ = self.advance()
            break
          }
          _ => raise self.err("expected ',' or ']' in tuple type")
        }
      }
      TupleType(elems)
    }
    LBrace => ObjectType(self.parse_prop_sigs())
    Ident(name) => {
      let _ = self.advance()
      // Support qualified type names like `A.B`
      let mut full = name
      while true {
        match self.peek().kind {
          Dot => {
            let _ = self.advance()
            let seg = self.expect_ident_or_kw_name()
            full = full + "." + seg
          }
          _ => break
        }
      }
      let targs = match self.peek().kind {
        Lt => self.parse_type_args()
        _ => []
      }
      TypeRef(full, targs)
    }
    _ => raise self.err("unexpected token in type expression")
  }
}

///|
fn Parser::parse_param_list(self : Parser) -> Array[Param] raise TsError {
  match self.peek().kind {
    LParen => { let _ = self.advance() }
    _ => raise self.err("expected '(' for parameter list")
  }
  let params : Array[Param] = []
  while true {
    match self.peek().kind {
      RParen => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated parameter list")
      _ => ()
    }
    // Optional parameter visibility/readonly modifiers in constructors
    match self.peek().kind {
      KwPublic | KwPrivate | KwProtected => { let _ = self.advance() }
      _ => ()
    }
    match self.peek().kind {
      KwReadonly => { let _ = self.advance() }
      _ => ()
    }
    let is_rest = match self.peek().kind {
      Spread => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    let name = self.expect_ident_or_kw_name()
    let optional = match self.peek().kind {
      Question => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    let ty : TypeExpr? = match self.peek().kind {
      Colon => {
        let _ = self.advance()
        Some(self.parse_type_expr())
      }
      _ => None
    }
    let default_val : Expr? = match self.peek().kind {
      Eq => {
        let _ = self.advance()
        Some(self.parse_expr(0))
      }
      _ => None
    }
    params.push({ name, optional, is_rest, ty, default_val })
    match self.peek().kind {
      Comma => { let _ = self.advance() }
      RParen => {
        let _ = self.advance()
        break
      }
      _ => raise self.err("expected ',' or ')' in parameter list")
    }
  }
  params
}

///|
fn Parser::parse_block(self : Parser) -> Array[Stmt] raise TsError {
  match self.peek().kind {
    LBrace => { let _ = self.advance() }
    _ => raise self.err("expected '{' to start block")
  }
  let stmts : Array[Stmt] = []
  while true {
    match self.peek().kind {
      RBrace => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated block")
      Semi => {
        let _ = self.advance()
        continue
      }
      _ => stmts.push(self.parse_stmt())
    }
  }
  stmts
}

///|
fn Parser::try_parse_arrow_fn(self : Parser) -> Expr? {
  let saved = self.save()
  let res : Expr? = try {
    let is_async = match self.peek().kind {
      KwAsync => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    // Single-ident arrow: `x => ...` or `async x => ...`
    match self.peek().kind {
      Ident(p) =>
        match self.peek_at(1).kind {
          Arrow => {
            let _ = self.advance()
            let _ = self.advance()
            let body = self.parse_arrow_body()
            return Some(ArrowFn(is_async, [], [{ name: p, optional: false, is_rest: false, ty: None, default_val: None }], None, body))
          }
          _ => {
            self.restore(saved)
            return None
          }
        }
      _ => ()
    }
    let tparams = match self.peek().kind {
      Lt => self.parse_type_params()
      _ => []
    }
    match self.peek().kind {
      LParen => ()
      _ => {
        self.restore(saved)
        return None
      }
    }
    let params = self.parse_param_list()
    let ret_ty : TypeExpr? = match self.peek().kind {
      Colon => {
        let _ = self.advance()
        Some(self.parse_type_expr())
      }
      _ => None
    }
    match self.peek().kind {
      Arrow => {
        let _ = self.advance()
        let body = self.parse_arrow_body()
        Some(ArrowFn(is_async, tparams, params, ret_ty, body))
      }
      _ => {
        self.restore(saved)
        None
      }
    }
  } catch {
    _ => {
      self.restore(saved)
      None
    }
  }
  res
}

///|
fn Parser::parse_arrow_body(self : Parser) -> ArrowBody raise TsError {
  match self.peek().kind {
    LBrace => BlockBody(self.parse_block())
    _ => ExprBody(self.parse_expr(0))
  }
}

///|
fn Parser::parse_call_args(self : Parser) -> Array[Expr] raise TsError {
  match self.peek().kind {
    LParen => { let _ = self.advance() }
    _ => raise self.err("expected '(' for call arguments")
  }
  let args : Array[Expr] = []
  while true {
    match self.peek().kind {
      RParen => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated call arguments")
      _ => ()
    }
    // Skip optional spread '...'
    match self.peek().kind {
      Spread => { let _ = self.advance() }
      _ => ()
    }
    args.push(self.parse_expr(0))
    match self.peek().kind {
      Comma => { let _ = self.advance() }
      RParen => {
        let _ = self.advance()
        break
      }
      _ => raise self.err("expected ',' or ')' in call arguments")
    }
  }
  args
}

///|
fn infix_bp(kind : TokKind) -> (Int, Int)? {
  match kind {
    Eq | PlusEq | MinusEq | StarEq | SlashEq => Some((2, 1))
    Question => Some((4, 3))
    Nullish => Some((6, 7))
    PipePipe => Some((8, 9))
    AmpAmp => Some((10, 11))
    Pipe => Some((12, 13))
    Caret => Some((14, 15))
    Amp => Some((16, 17))
    EqEq | BangEq | EqEqEq | BangEqEq => Some((18, 19))
    Lt | LtEq | Gt | GtEq | KwIn | KwAs => Some((20, 21))
    Shl | Shr => Some((22, 23))
    Plus | Minus => Some((24, 25))
    Star | Slash | Percent => Some((26, 27))
    StarStar => Some((30, 29))
    _ => None
  }
}

///|
/// Pratt expression parser with precedence climbing, generic call lookahead,
/// `await` prefix expressions, `as Type` casts, optional chaining, and arrows.
fn Parser::parse_expr(self : Parser, min_bp : Int) -> Expr raise TsError {
  let mut lhs = self.parse_prefix_expr()

  while true {
    // Postfix operators (highest precedence = 32)
    if min_bp <= 32 {
      match self.peek().kind {
        Dot => {
          let _ = self.advance()
          let prop = self.expect_ident_or_kw_name()
          lhs = Member(lhs, prop, false)
          continue
        }
        OptChain => {
          let _ = self.advance()
          let prop = self.expect_ident_or_kw_name()
          lhs = Member(lhs, prop, true)
          continue
        }
        LBracket => {
          let _ = self.advance()
          let idx = self.parse_expr(0)
          match self.peek().kind {
            RBracket => { let _ = self.advance() }
            _ => raise self.err("expected ']' after index")
          }
          lhs = Index(lhs, idx)
          continue
        }
        LParen => {
          let args = self.parse_call_args()
          lhs = Call(lhs, [], args)
          continue
        }
        Bang => {
          let _ = self.advance()
          lhs = NonNull(lhs)
          continue
        }
        Lt => {
          // Speculative generic call: `fnName<T, U>(args)` vs `<` comparison
          let saved = self.save()
          let generic_call : Expr? = try {
            let targs = self.parse_type_args()
            match self.peek().kind {
              LParen => {
                let args = self.parse_call_args()
                Some(Call(lhs, targs, args))
              }
              _ => {
                self.restore(saved)
                None
              }
            }
          } catch {
            _ => {
              self.restore(saved)
              None
            }
          }
          match generic_call {
            Some(c) => {
              lhs = c
              continue
            }
            None => ()
          }
        }
        _ => ()
      }
    }

    let op_tok = self.peek().kind
    match infix_bp(op_tok) {
      None => break
      Some((lbp, rbp)) => {
        if lbp < min_bp {
          break
        }
        let _ = self.advance()
        match op_tok {
          KwAs => {
            let target_ty = self.parse_type_expr()
            lhs = AsExpr(lhs, target_ty)
          }
          Question => {
            let then_e = self.parse_expr(0)
            match self.peek().kind {
              Colon => { let _ = self.advance() }
              _ => raise self.err("expected ':' in ternary expression")
            }
            let else_e = self.parse_expr(rbp)
            lhs = Ternary(lhs, then_e, else_e)
          }
          Eq => lhs = Assign(AssignEq, lhs, self.parse_expr(rbp))
          PlusEq => lhs = Assign(AddAssign, lhs, self.parse_expr(rbp))
          MinusEq => lhs = Assign(SubAssign, lhs, self.parse_expr(rbp))
          StarEq => lhs = Assign(MulAssign, lhs, self.parse_expr(rbp))
          SlashEq => lhs = Assign(DivAssign, lhs, self.parse_expr(rbp))
          _ => {
            let rhs = self.parse_expr(rbp)
            let bin = match op_tok {
              Plus => Add
              Minus => Sub
              Star => Mul
              Slash => Div
              Percent => Mod
              StarStar => Pow
              EqEq => Eq
              BangEq => Neq
              EqEqEq => StrictEq
              BangEqEq => StrictNeq
              Lt => Lt
              LtEq => Lte
              Gt => Gt
              GtEq => Gte
              AmpAmp => LogAnd
              PipePipe => LogOr
              Nullish => Nullish
              Amp => BitAnd
              Pipe => BitOr
              Caret => BitXor
              Shl => Shl
              Shr => Shr
              KwIn => InOp
              _ => Add
            }
            lhs = Binary(bin, lhs, rhs)
          }
        }
      }
    }
  }
  lhs
}

///|
fn Parser::parse_prefix_expr(self : Parser) -> Expr raise TsError {
  // Speculative arrow function check (`async (...) =>`, `(...) =>`, `<T>(...) =>`, `x =>`)
  match self.peek().kind {
    KwAsync | LParen | Lt | Ident(_) =>
      match self.try_parse_arrow_fn() {
        Some(af) => return af
        None => ()
      }
    _ => ()
  }

  let tok = self.peek()
  match tok.kind {
    KwAwait => {
      let _ = self.advance()
      Await(self.parse_expr(31))
    }
    KwNew => {
      let _ = self.advance()
      let mut callee : Expr = Ident(self.expect_ident_or_kw_name())
      while true {
        match self.peek().kind {
          Dot => {
            let _ = self.advance()
            callee = Member(callee, self.expect_ident_or_kw_name(), false)
          }
          _ => break
        }
      }
      let targs = match self.peek().kind {
        Lt => self.parse_type_args()
        _ => []
      }
      let args = match self.peek().kind {
        LParen => self.parse_call_args()
        _ => []
      }
      NewExpr(callee, targs, args)
    }
    Minus => {
      let _ = self.advance()
      Unary(Neg, self.parse_expr(31))
    }
    Plus => {
      let _ = self.advance()
      Unary(Pos, self.parse_expr(31))
    }
    Bang => {
      let _ = self.advance()
      Unary(Not, self.parse_expr(31))
    }
    Tilde => {
      let _ = self.advance()
      Unary(BitNot, self.parse_expr(31))
    }
    KwTypeof => {
      let _ = self.advance()
      Unary(TypeOfOp, self.parse_expr(31))
    }
    IntLit(v) => { let _ = self.advance(); NumLit(v) }
    FloatLit(s) => { let _ = self.advance(); FloatLit(s) }
    StrLit(s) => { let _ = self.advance(); StrLit(s) }
    KwTrue => { let _ = self.advance(); BoolLit(true) }
    KwFalse => { let _ = self.advance(); BoolLit(false) }
    KwNull => { let _ = self.advance(); NullLit }
    KwUndefined => { let _ = self.advance(); UndefinedLit }
    Ident(s) => { let _ = self.advance(); Ident(s) }
    TemplateNoSub(s) => { let _ = self.advance(); TemplateLit([s], []) }
    TemplateHead(s) => {
      let _ = self.advance()
      let quasis : Array[String] = [s]
      let exprs : Array[Expr] = []
      while true {
        exprs.push(self.parse_expr(0))
        match self.advance().kind {
          TemplateMid(m) => quasis.push(m)
          TemplateTail(t) => {
            quasis.push(t)
            break
          }
          _ => raise self.err("expected template literal continuation")
        }
      }
      TemplateLit(quasis, exprs)
    }
    LParen => {
      let _ = self.advance()
      let e = self.parse_expr(0)
      match self.peek().kind {
        RParen => { let _ = self.advance() }
        _ => raise self.err("expected ')'")
      }
      e
    }
    LBracket => {
      let _ = self.advance()
      let elems : Array[Expr] = []
      while true {
        match self.peek().kind {
          RBracket => {
            let _ = self.advance()
            break
          }
          Eof => raise self.err("unterminated array literal")
          _ => ()
        }
        match self.peek().kind {
          Spread => { let _ = self.advance() }
          _ => ()
        }
        elems.push(self.parse_expr(0))
        match self.peek().kind {
          Comma => { let _ = self.advance() }
          RBracket => {
            let _ = self.advance()
            break
          }
          _ => raise self.err("expected ',' or ']' in array literal")
        }
      }
      ArrayLit(elems)
    }
    LBrace => {
      let _ = self.advance()
      let fields : Array[(String, Expr)] = []
      while true {
        match self.peek().kind {
          RBrace => {
            let _ = self.advance()
            break
          }
          Eof => raise self.err("unterminated object literal")
          _ => ()
        }
        match self.peek().kind {
          Spread => {
            let _ = self.advance()
            let sp = self.parse_expr(0)
            fields.push(("...", sp))
          }
          _ => {
            let key = match self.peek().kind {
              StrLit(s) => { let _ = self.advance(); s }
              _ => self.expect_ident_or_kw_name()
            }
            let val = match self.peek().kind {
              Colon => {
                let _ = self.advance()
                self.parse_expr(0)
              }
              _ => Ident(key)
            }
            fields.push((key, val))
          }
        }
        match self.peek().kind {
          Comma => { let _ = self.advance() }
          RBrace => {
            let _ = self.advance()
            break
          }
          _ => raise self.err("expected ',' or '}' in object literal")
        }
      }
      ObjectLit(fields)
    }
    _ => raise self.err("unexpected token in expression")
  }
}

///|
fn Parser::parse_interface_decl(self : Parser, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // 'interface'
  let name = self.expect_ident_or_kw_name()
  let tparams = self.parse_type_params()
  let bases : Array[TypeExpr] = []
  match self.peek().kind {
    KwExtends => {
      let _ = self.advance()
      while true {
        bases.push(self.parse_type_expr())
        match self.peek().kind {
          Comma => { let _ = self.advance() }
          _ => break
        }
      }
    }
    _ => ()
  }
  let props = self.parse_prop_sigs()
  Interface(name, tparams, bases, props, is_export)
}

///|
fn Parser::parse_type_alias(self : Parser, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // 'type'
  let name = self.expect_ident_or_kw_name()
  let tparams = self.parse_type_params()
  match self.peek().kind {
    Eq => { let _ = self.advance() }
    _ => raise self.err("expected '=' in type alias")
  }
  let raw_ty = self.parse_type_expr()
  self.eat_semi()
  let ty = if tparams.length() > 0 {
    Generic(name, tparams, raw_ty)
  } else {
    raw_ty
  }
  TypeAlias(name, tparams, ty, is_export)
}

///|
fn Parser::parse_enum_decl(self : Parser, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // 'enum'
  let name = self.expect_ident_or_kw_name()
  match self.peek().kind {
    LBrace => { let _ = self.advance() }
    _ => raise self.err("expected '{' in enum declaration")
  }
  let members : Array[(String, Expr?)] = []
  while true {
    match self.peek().kind {
      RBrace => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated enum declaration")
      _ => ()
    }
    let mname = self.expect_ident_or_kw_name()
    let init : Expr? = match self.peek().kind {
      Eq => {
        let _ = self.advance()
        Some(self.parse_expr(0))
      }
      _ => None
    }
    members.push((mname, init))
    match self.peek().kind {
      Comma => { let _ = self.advance() }
      RBrace => {
        let _ = self.advance()
        break
      }
      _ => raise self.err("expected ',' or '}' in enum")
    }
  }
  EnumDecl(name, members, is_export)
}

///|
fn Parser::parse_fn_decl(self : Parser, is_async : Bool, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // 'function'
  let name = self.expect_ident_or_kw_name()
  let tparams = self.parse_type_params()
  let params = self.parse_param_list()
  let ret_ty : TypeExpr? = match self.peek().kind {
    Colon => {
      let _ = self.advance()
      Some(self.parse_type_expr())
    }
    _ => None
  }
  let body = self.parse_block()
  FnDecl(name, is_async, tparams, params, ret_ty, body, is_export)
}

///|
fn Parser::parse_class_decl(self : Parser, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // 'class'
  let name = self.expect_ident_or_kw_name()
  let tparams = self.parse_type_params()
  let ext : TypeExpr? = match self.peek().kind {
    KwExtends => {
      let _ = self.advance()
      Some(self.parse_type_expr())
    }
    _ => None
  }
  let impls : Array[TypeExpr] = []
  match self.peek().kind {
    KwImplements => {
      let _ = self.advance()
      while true {
        impls.push(self.parse_type_expr())
        match self.peek().kind {
          Comma => { let _ = self.advance() }
          _ => break
        }
      }
    }
    _ => ()
  }
  match self.peek().kind {
    LBrace => { let _ = self.advance() }
    _ => raise self.err("expected '{' in class body")
  }
  let members : Array[ClassMember] = []
  while true {
    match self.peek().kind {
      RBrace => {
        let _ = self.advance()
        break
      }
      Eof => raise self.err("unterminated class body")
      Semi => {
        let _ = self.advance()
        continue
      }
      _ => ()
    }
    let vis = match self.peek().kind {
      KwPublic => { let _ = self.advance(); PubVis }
      KwPrivate => { let _ = self.advance(); PrivVis }
      KwProtected => { let _ = self.advance(); ProtVis }
      _ => PubVis
    }
    let is_ro = match self.peek().kind {
      KwReadonly => { let _ = self.advance(); true }
      _ => false
    }
    match self.peek().kind {
      KwConstructor => {
        let _ = self.advance()
        let params = self.parse_param_list()
        let body = self.parse_block()
        members.push(ClassCtor(params, body))
        continue
      }
      _ => ()
    }
    let is_async = match self.peek().kind {
      KwAsync => {
        let _ = self.advance()
        true
      }
      _ => false
    }
    let mname = self.expect_ident_or_kw_name()
    match self.peek().kind {
      Lt | LParen => {
        let mtp = self.parse_type_params()
        let params = self.parse_param_list()
        let ret : TypeExpr? = match self.peek().kind {
          Colon => {
            let _ = self.advance()
            Some(self.parse_type_expr())
          }
          _ => None
        }
        let body = self.parse_block()
        members.push(ClassMethod(vis, is_async, mname, mtp, params, ret, body))
      }
      _ => {
        let fty : TypeExpr? = match self.peek().kind {
          Colon => {
            let _ = self.advance()
            Some(self.parse_type_expr())
          }
          _ => None
        }
        let init : Expr? = match self.peek().kind {
          Eq => {
            let _ = self.advance()
            Some(self.parse_expr(0))
          }
          _ => None
        }
        self.eat_semi()
        members.push(ClassField(vis, is_ro, mname, fty, init))
      }
    }
  }
  ClassDecl(name, tparams, ext, impls, members, is_export)
}

///|
fn Parser::parse_var_decl(self : Parser, kind : VarKind, is_export : Bool) -> Stmt raise TsError {
  let _ = self.advance() // const/let/var
  let name = self.expect_ident_or_kw_name()
  let ty : TypeExpr? = match self.peek().kind {
    Colon => {
      let _ = self.advance()
      Some(self.parse_type_expr())
    }
    _ => None
  }
  let init : Expr? = match self.peek().kind {
    Eq => {
      let _ = self.advance()
      Some(self.parse_expr(0))
    }
    _ => None
  }
  self.eat_semi()
  VarDecl(kind, name, ty, init, is_export)
}

///|
fn Parser::parse_stmt(self : Parser) -> Stmt raise TsError {
  let is_export = match self.peek().kind {
    KwExport => {
      let _ = self.advance()
      true
    }
    _ => false
  }

  match self.peek().kind {
    KwImport => {
      let _ = self.advance()
      let names : Array[String] = []
      match self.peek().kind {
        KwType => { let _ = self.advance() }
        _ => ()
      }
      match self.peek().kind {
        LBrace => {
          let _ = self.advance()
          while true {
            match self.peek().kind {
              RBrace => {
                let _ = self.advance()
                break
              }
              _ => ()
            }
            names.push(self.expect_ident_or_kw_name())
            match self.peek().kind {
              Comma => { let _ = self.advance() }
              RBrace => {
                let _ = self.advance()
                break
              }
              _ => raise self.err("expected ',' or '}' in import")
            }
          }
        }
        _ => names.push(self.expect_ident_or_kw_name())
      }
      match self.peek().kind {
        KwFrom => { let _ = self.advance() }
        _ => raise self.err("expected 'from' in import")
      }
      let mod_path = match self.advance().kind {
        StrLit(s) => s
        _ => raise self.err("expected module string in import")
      }
      self.eat_semi()
      ImportDecl(names, mod_path)
    }
    KwInterface => self.parse_interface_decl(is_export)
    KwType => self.parse_type_alias(is_export)
    KwEnum => self.parse_enum_decl(is_export)
    KwClass => self.parse_class_decl(is_export)
    KwAsync =>
      match self.peek_at(1).kind {
        KwFunction => {
          let _ = self.advance()
          self.parse_fn_decl(true, is_export)
        }
        _ => {
          let e = self.parse_expr(0)
          self.eat_semi()
          ExprStmt(e)
        }
      }
    KwFunction => self.parse_fn_decl(false, is_export)
    KwConst => self.parse_var_decl(ConstVar, is_export)
    KwLet => self.parse_var_decl(LetVar, is_export)
    KwVar => self.parse_var_decl(MutVar, is_export)
    KwReturn => {
      let _ = self.advance()
      match self.peek().kind {
        Semi | RBrace | Eof => {
          self.eat_semi()
          Return(None)
        }
        _ => {
          let e = self.parse_expr(0)
          self.eat_semi()
          Return(Some(e))
        }
      }
    }
    KwBreak => {
      let _ = self.advance()
      self.eat_semi()
      BreakStmt
    }
    KwContinue => {
      let _ = self.advance()
      self.eat_semi()
      ContinueStmt
    }
    KwIf => {
      let _ = self.advance()
      match self.peek().kind {
        LParen => { let _ = self.advance() }
        _ => raise self.err("expected '(' after if")
      }
      let cond = self.parse_expr(0)
      match self.peek().kind {
        RParen => { let _ = self.advance() }
        _ => raise self.err("expected ')' after if condition")
      }
      let then_b = self.parse_block()
      let else_b : Array[Stmt]? = match self.peek().kind {
        KwElse => {
          let _ = self.advance()
          match self.peek().kind {
            KwIf => Some([self.parse_stmt()])
            _ => Some(self.parse_block())
          }
        }
        _ => None
      }
      IfStmt(cond, then_b, else_b)
    }
    KwWhile => {
      let _ = self.advance()
      match self.peek().kind {
        LParen => { let _ = self.advance() }
        _ => raise self.err("expected '(' after while")
      }
      let cond = self.parse_expr(0)
      match self.peek().kind {
        RParen => { let _ = self.advance() }
        _ => raise self.err("expected ')' after while condition")
      }
      WhileStmt(cond, self.parse_block())
    }
    KwFor => {
      let _ = self.advance()
      match self.peek().kind {
        LParen => { let _ = self.advance() }
        _ => raise self.err("expected '(' after for")
      }
      match self.peek().kind {
        KwConst | KwLet | KwVar => { let _ = self.advance() }
        _ => ()
      }
      let binding = self.expect_ident_or_kw_name()
      match self.peek().kind {
        KwOf => { let _ = self.advance() }
        _ => raise self.err("expected 'of' in for-of loop")
      }
      let iter = self.parse_expr(0)
      match self.peek().kind {
        RParen => { let _ = self.advance() }
        _ => raise self.err("expected ')' after for-of header")
      }
      ForOfStmt(binding, iter, self.parse_block())
    }
    KwTry => {
      let _ = self.advance()
      let try_b = self.parse_block()
      let mut catch_var : String? = None
      let mut catch_b : Array[Stmt] = []
      match self.peek().kind {
        KwCatch => {
          let _ = self.advance()
          match self.peek().kind {
            LParen => {
              let _ = self.advance()
              catch_var = Some(self.expect_ident_or_kw_name())
              match self.peek().kind {
                Colon => {
                  let _ = self.advance()
                  let _ = self.parse_type_expr()
                }
                _ => ()
              }
              match self.peek().kind {
                RParen => { let _ = self.advance() }
                _ => raise self.err("expected ')' in catch")
              }
            }
            _ => ()
          }
          catch_b = self.parse_block()
        }
        _ => ()
      }
      let fin_b : Array[Stmt]? = match self.peek().kind {
        KwFinally => {
          let _ = self.advance()
          Some(self.parse_block())
        }
        _ => None
      }
      TryCatch(try_b, catch_var, catch_b, fin_b)
    }
    KwThrow => {
      let _ = self.advance()
      let e = self.parse_expr(0)
      self.eat_semi()
      ThrowStmt(e)
    }
    _ => {
      let e = self.parse_expr(0)
      self.eat_semi()
      ExprStmt(e)
    }
  }
}

///|
pub fn parse_typescript(src : String) -> Program raise TsError {
  let tokens = lex_typescript(src)
  let p = Parser::new(tokens)
  let stmts : Array[Stmt] = []
  while true {
    match p.peek().kind {
      Eof => break
      Semi => {
        let _ = p.advance()
        continue
      }
      _ => stmts.push(p.parse_stmt())
    }
  }
  { stmts, }
}
