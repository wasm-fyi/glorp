///|
priv struct Parser {
  toks : Array[Token]
  mut pos : Int
  mut error_count : Int
  mut expr_nodes : Int
  mut pat_nodes : Int
}

///|
fn Parser::peek(self : Parser) -> TokKind {
  if self.pos < self.toks.length() {
    self.toks[self.pos].kind
  } else {
    Eof
  }
}

///|
fn Parser::peek_at(self : Parser, off : Int) -> TokKind {
  let idx = self.pos + off
  if idx < self.toks.length() {
    self.toks[idx].kind
  } else {
    Eof
  }
}

///|
fn Parser::advance(self : Parser) -> TokKind {
  let k = self.peek()
  if self.pos < self.toks.length() {
    self.pos += 1
  }
  k
}

///|
fn Parser::eat(self : Parser, k : TokKind) -> Bool {
  if self.peek() == k {
    self.pos += 1
    true
  } else {
    false
  }
}

///|
fn Parser::is_open_brace(self : Parser) -> Bool {
  match self.peek() {
    LBrace | VOpen => true
    _ => false
  }
}

///|
fn Parser::is_close_brace(self : Parser) -> Bool {
  match self.peek() {
    RBrace | VClose => true
    _ => false
  }
}

///|
fn Parser::is_semi(self : Parser) -> Bool {
  match self.peek() {
    Semi | VSemi => true
    _ => false
  }
}

///|
fn Parser::eat_open_brace(self : Parser) -> Bool {
  if self.is_open_brace() {
    self.pos += 1
    true
  } else {
    false
  }
}

///|
fn Parser::eat_close_brace(self : Parser) -> Bool {
  if self.is_close_brace() {
    self.pos += 1
    true
  } else {
    false
  }
}

///|
fn Parser::skip_semis(self : Parser) -> Unit {
  while self.is_semi() {
    self.pos += 1
  }
}

///|
fn infix_prec_assoc(op : String) -> (Int, Bool) {
  // Returns (precedence 0..9, is_right_assoc)
  match op {
    "." => (9, true)
    "^" | "^^" | "**" => (8, true)
    "*" | "/" | "`div`" | "`mod`" => (7, false)
    "+" | "-" => (6, false)
    ":" | "++" => (5, true)
    "==" | "/=" | "<" | "<=" | ">" | ">=" | "`elem`" => (4, false)
    "&&" => (3, true)
    "||" => (2, true)
    ">>" | ">>=" | "<$>" | "<*>" | "<|>" => (1, false)
    "$" => (0, true)
    _ => (9, false)
  }
}

///|
fn Parser::peek_infix_op(self : Parser) -> String? {
  match self.peek() {
    VarSym(s) => Some(s)
    ConSym(s) => Some(s)
    Backtick =>
      match self.peek_at(1) {
        VarId(s) | ConId(s) =>
          if self.peek_at(2) == Backtick {
            Some("`" + s + "`")
          } else {
            None
          }
        _ => None
      }
    _ => None
  }
}

///|
fn Parser::consume_infix_op(self : Parser) -> String {
  match self.advance() {
    VarSym(s) | ConSym(s) => s
    Backtick => {
      let name = match self.advance() {
        VarId(s) | ConId(s) => s
        _ => "?"
      }
      let _ = self.eat(Backtick)
      "`" + name + "`"
    }
    _ => "?"
  }
}

///|
fn Parser::parse_type(self : Parser) -> HsType {
  let left = self.parse_type_app()
  if self.eat(FatArrow) {
    let right = self.parse_type()
    TyFun(left, right)
  } else if self.eat(Arrow) {
    let right = self.parse_type()
    TyFun(left, right)
  } else {
    left
  }
}

///|
fn Parser::parse_type_app(self : Parser) -> HsType {
  let mut t = self.parse_type_atom()
  while true {
    match self.peek() {
      VarId(_) | ConId(_) | LParen | LBracket => {
        let arg = self.parse_type_atom()
        t = TyApp(t, arg)
      }
      _ => break
    }
  }
  t
}

///|
fn Parser::parse_type_atom(self : Parser) -> HsType {
  match self.advance() {
    VarId(s) => TyVar(s)
    ConId(s) => TyCon(s)
    LBracket => {
      let inner = self.parse_type()
      let _ = self.eat(RBracket)
      TyList(inner)
    }
    LParen => {
      if self.eat(RParen) {
        return TyTuple([])
      }
      let first = self.parse_type()
      if self.eat(Comma) {
        let elems : Array[HsType] = [first]
        elems.push(self.parse_type())
        while self.eat(Comma) {
          elems.push(self.parse_type())
        }
        let _ = self.eat(RParen)
        TyTuple(elems)
      } else {
        let _ = self.eat(RParen)
        first
      }
    }
    _ => {
      self.error_count += 1
      TyCon("Error")
    }
  }
}

///|
fn Parser::can_start_pat_atom(self : Parser) -> Bool {
  match self.peek() {
    VarId(_) | ConId(_) | KwUnderscore | IntLit(_) | StrLit(_) | CharLit(_) | LParen | LBracket => true
    _ => false
  }
}

///|
fn Parser::parse_pat(self : Parser) -> HsPat {
  let p = self.parse_pat_app()
  match self.peek() {
    ConSym(":") => {
      let _ = self.advance()
      self.pat_nodes += 1
      let rhs = self.parse_pat()
      PInfix(":", p, rhs)
    }
    _ => p
  }
}

///|
fn Parser::parse_pat_app(self : Parser) -> HsPat {
  match self.peek() {
    ConId(c) => {
      let _ = self.advance()
      let args : Array[HsPat] = []
      while self.can_start_pat_atom() {
        args.push(self.parse_pat_atom())
      }
      self.pat_nodes += 1
      PCon(c, args)
    }
    _ => self.parse_pat_atom()
  }
}

///|
fn Parser::parse_pat_atom(self : Parser) -> HsPat {
  self.pat_nodes += 1
  match self.advance() {
    VarId(s) =>
      if self.eat(At) {
        let inner = self.parse_pat_atom()
        PAs(s, inner)
      } else {
        PVar(s)
      }
    ConId(c) => PCon(c, [])
    KwUnderscore => PWild
    IntLit(v) => PInt(v)
    StrLit(s) => PStr(s)
    CharLit(c) => PInt(c.to_int64())
    LBracket => {
      let elems : Array[HsPat] = []
      if !self.eat(RBracket) {
        elems.push(self.parse_pat())
        while self.eat(Comma) {
          elems.push(self.parse_pat())
        }
        let _ = self.eat(RBracket)
      }
      PList(elems)
    }
    LParen => {
      if self.eat(RParen) {
        return PTuple([])
      }
      let first = self.parse_pat()
      if self.eat(Comma) {
        let elems : Array[HsPat] = [first]
        elems.push(self.parse_pat())
        while self.eat(Comma) {
          elems.push(self.parse_pat())
        }
        let _ = self.eat(RParen)
        PTuple(elems)
      } else {
        let _ = self.eat(RParen)
        first
      }
    }
    _ => {
      self.error_count += 1
      PWild
    }
  }
}

///|
fn Parser::can_start_expr_atom(self : Parser) -> Bool {
  match self.peek() {
    VarId(_) | ConId(_) | IntLit(_) | FloatLit(_) | StrLit(_) | CharLit(_) | LParen | LBracket => true
    _ => false
  }
}

///|
fn Parser::parse_expr(self : Parser) -> HsExpr {
  self.parse_infix(0)
}

///|
fn Parser::parse_infix(self : Parser, min_prec : Int) -> HsExpr {
  let mut lhs = self.parse_app_or_prefix()
  while true {
    match self.peek_infix_op() {
      None => break
      Some(op) => {
        let (prec, is_right) = infix_prec_assoc(op)
        if prec < min_prec {
          break
        }
        let _ = self.consume_infix_op()
        let next_min = if is_right { prec } else { prec + 1 }
        let rhs = self.parse_infix(next_min)
        self.expr_nodes += 1
        lhs = EInfix(op, lhs, rhs)
      }
    }
  }
  lhs
}

///|
fn Parser::parse_app_or_prefix(self : Parser) -> HsExpr {
  match self.peek() {
    Backslash => {
      let _ = self.advance()
      let pats : Array[HsPat] = []
      while self.can_start_pat_atom() {
        pats.push(self.parse_pat_atom())
      }
      let _ = self.eat(Arrow)
      let body = self.parse_expr()
      self.expr_nodes += 1
      ELam(pats, body)
    }
    KwLet => {
      let _ = self.advance()
      let decls = self.parse_decl_block()
      let _ = self.eat(KwIn)
      let body = self.parse_expr()
      self.expr_nodes += 1
      ELet(decls, body)
    }
    KwIf => {
      let _ = self.advance()
      let c = self.parse_expr()
      let _ = self.eat(KwThen)
      let t = self.parse_expr()
      let _ = self.eat(KwElse)
      let f = self.parse_expr()
      self.expr_nodes += 1
      EIf(c, t, f)
    }
    KwCase => {
      let _ = self.advance()
      let scr = self.parse_expr()
      let _ = self.eat(KwOf)
      let alts = self.parse_case_alts()
      self.expr_nodes += 1
      ECase(scr, alts)
    }
    KwDo => {
      let _ = self.advance()
      let stmts = self.parse_do_block()
      self.expr_nodes += 1
      EDo(stmts)
    }
    VarSym("-") => {
      let _ = self.advance()
      let arg = self.parse_app_or_prefix()
      self.expr_nodes += 1
      EApp(EVar("negate"), arg)
    }
    _ => {
      let mut f = self.parse_expr_atom()
      while self.can_start_expr_atom() {
        let arg = self.parse_expr_atom()
        self.expr_nodes += 1
        f = EApp(f, arg)
      }
      f
    }
  }
}

///|
fn Parser::parse_expr_atom(self : Parser) -> HsExpr {
  self.expr_nodes += 1
  match self.advance() {
    VarId(s) => EVar(s)
    ConId(s) => ECon(s)
    IntLit(v) => EInt(v)
    FloatLit(s) => EFloat(s)
    StrLit(s) => EStr(s)
    CharLit(c) => EChar(c)
    LBracket => {
      if self.eat(RBracket) {
        return EList([])
      }
      let first = self.parse_expr()
      if self.eat(Pipe) {
        // List comprehension `[ e | q1, q2, ... ]`
        let quals : Array[HsStmt] = []
        quals.push(self.parse_qual())
        while self.eat(Comma) {
          quals.push(self.parse_qual())
        }
        let _ = self.eat(RBracket)
        EListComp(first, quals)
      } else if self.eat(DotDot) {
        let hi = self.parse_expr()
        let _ = self.eat(RBracket)
        EApp(EApp(EVar("enumFromTo"), first), hi)
      } else {
        let elems : Array[HsExpr] = [first]
        while self.eat(Comma) {
          elems.push(self.parse_expr())
        }
        let _ = self.eat(RBracket)
        EList(elems)
      }
    }
    LParen => {
      if self.eat(RParen) {
        return ETuple([])
      }
      // Check operator section `(op)` or `(e)`
      match self.peek() {
        VarSym(op) | ConSym(op) => {
          if self.peek_at(1) == RParen {
            let _ = self.advance()
            let _ = self.advance()
            return EVar(op)
          }
        }
        _ => ()
      }
      let first = self.parse_expr()
      if self.eat(Comma) {
        let elems : Array[HsExpr] = [first]
        elems.push(self.parse_expr())
        while self.eat(Comma) {
          elems.push(self.parse_expr())
        }
        let _ = self.eat(RParen)
        ETuple(elems)
      } else {
        let _ = self.eat(RParen)
        first
      }
    }
    _ => {
      self.error_count += 1
      EVar("__err")
    }
  }
}

///|
fn Parser::parse_qual(self : Parser) -> HsStmt {
  if self.eat(KwLet) {
    let ds = self.parse_decl_block()
    return LetStmt(ds)
  }
  // Lookahead to distinguish `pat <- expr` vs `guard_expr`
  let saved = self.pos
  let saved_errs = self.error_count
  let p = self.parse_pat()
  if self.eat(LeftArrow) {
    let rhs = self.parse_expr()
    BindStmt(p, rhs)
  } else {
    self.pos = saved
    self.error_count = saved_errs
    ExprStmt(self.parse_expr())
  }
}

///|
fn Parser::parse_do_block(self : Parser) -> Array[HsStmt] {
  let stmts : Array[HsStmt] = []
  if !self.eat_open_brace() {
    self.error_count += 1
    return stmts
  }
  while !self.is_close_brace() && self.peek() != Eof {
    self.skip_semis()
    if self.is_close_brace() || self.peek() == Eof {
      break
    }
    if self.eat(KwLet) {
      let ds = self.parse_decl_block()
      stmts.push(LetStmt(ds))
    } else {
      let saved = self.pos
      let saved_errs = self.error_count
      let p = self.parse_pat()
      if self.eat(LeftArrow) {
        let rhs = self.parse_expr()
        stmts.push(BindStmt(p, rhs))
      } else {
        self.pos = saved
        self.error_count = saved_errs
        stmts.push(ExprStmt(self.parse_expr()))
      }
    }
    self.skip_semis()
  }
  let _ = self.eat_close_brace()
  stmts
}

///|
fn Parser::parse_case_alts(self : Parser) -> Array[HsCaseAlt] {
  let alts : Array[HsCaseAlt] = []
  if !self.eat_open_brace() {
    self.error_count += 1
    return alts
  }
  while !self.is_close_brace() && self.peek() != Eof {
    self.skip_semis()
    if self.is_close_brace() || self.peek() == Eof {
      break
    }
    let pat = self.parse_pat()
    let rhs = self.parse_rhs(Arrow)
    let wheres = if self.eat(KwWhere) {
      self.parse_decl_block()
    } else {
      []
    }
    alts.push({ pat, rhs, wheres })
    self.skip_semis()
  }
  let _ = self.eat_close_brace()
  alts
}

///|
fn Parser::parse_rhs(self : Parser, sep : TokKind) -> HsRhs {
  if self.peek() == Pipe {
    let guards : Array[(Array[HsStmt], HsExpr)] = []
    while self.eat(Pipe) {
      let qs : Array[HsStmt] = []
      qs.push(self.parse_qual())
      while self.eat(Comma) {
        qs.push(self.parse_qual())
      }
      let _ = self.eat(sep)
      let body = self.parse_expr()
      guards.push((qs, body))
    }
    Guarded(guards)
  } else {
    let _ = self.eat(sep)
    Unguarded(self.parse_expr())
  }
}

///|
fn Parser::parse_decl_block(self : Parser) -> Array[HsDecl] {
  let decls : Array[HsDecl] = []
  if !self.eat_open_brace() {
    self.error_count += 1
    return decls
  }
  while !self.is_close_brace() && self.peek() != Eof {
    self.skip_semis()
    if self.is_close_brace() || self.peek() == Eof {
      break
    }
    decls.push(self.parse_decl())
    self.skip_semis()
  }
  let _ = self.eat_close_brace()
  decls
}

///|
fn Parser::parse_decl(self : Parser) -> HsDecl {
  match self.peek() {
    KwData => {
      let _ = self.advance()
      let name = match self.advance() {
        ConId(s) => s
        _ => "Unknown"
      }
      let tparams : Array[String] = []
      while true {
        match self.peek() {
          VarId(v) => {
            let _ = self.advance()
            tparams.push(v)
          }
          _ => break
        }
      }
      let ctors : Array[HsDataCtor] = []
      if self.eat(Eq) {
        while true {
          let cname = match self.advance() {
            ConId(s) => s
            _ => "Ctor"
          }
          let fields : Array[HsType] = []
          while true {
            match self.peek() {
              VarId(_) | ConId(_) | LParen | LBracket => fields.push(self.parse_type_atom())
              _ => break
            }
          }
          ctors.push({ name: cname, fields })
          if !self.eat(Pipe) {
            break
          }
        }
      }
      let deriv : Array[String] = []
      if self.eat(KwDeriving) {
        if self.eat(LParen) {
          while !self.eat(RParen) && self.peek() != Eof {
            match self.advance() {
              ConId(c) => deriv.push(c)
              _ => ()
            }
            let _ = self.eat(Comma)
          }
        } else {
          match self.advance() {
            ConId(c) => deriv.push(c)
            _ => ()
          }
        }
      }
      DataDecl(name, tparams, ctors, deriv)
    }
    KwNewtype => {
      let _ = self.advance()
      let name = match self.advance() {
        ConId(s) => s
        _ => "Newtype"
      }
      let tparams : Array[String] = []
      while true {
        match self.peek() {
          VarId(v) => {
            let _ = self.advance()
            tparams.push(v)
          }
          _ => break
        }
      }
      let _ = self.eat(Eq)
      let cname = match self.advance() {
        ConId(s) => s
        _ => "Ctor"
      }
      let fields : Array[HsType] = [self.parse_type_atom()]
      NewtypeDecl(name, tparams, { name: cname, fields })
    }
    KwType => {
      let _ = self.advance()
      let name = match self.advance() {
        ConId(s) => s
        _ => "Alias"
      }
      let tparams : Array[String] = []
      while true {
        match self.peek() {
          VarId(v) => {
            let _ = self.advance()
            tparams.push(v)
          }
          _ => break
        }
      }
      let _ = self.eat(Eq)
      let ty = self.parse_type()
      TypeAlias(name, tparams, ty)
    }
    VarId(first_name) => {
      // Distinguish: type sig `f, g :: ty` vs fun bind `f p1 p2 = rhs` vs pat bind `x = rhs`
      if self.peek_at(1) == DoubleColon || self.peek_at(1) == Comma {
        let names : Array[String] = [first_name]
        let _ = self.advance()
        while self.eat(Comma) {
          match self.advance() {
            VarId(n) => names.push(n)
            _ => ()
          }
        }
        let _ = self.eat(DoubleColon)
        let ty = self.parse_type()
        return TypeSig(names, ty)
      }
      let _ = self.advance()
      let pats : Array[HsPat] = []
      while self.can_start_pat_atom() {
        pats.push(self.parse_pat_atom())
      }
      let rhs = self.parse_rhs(Eq)
      let wh = if self.eat(KwWhere) {
        self.parse_decl_block()
      } else {
        []
      }
      FunBind(first_name, pats, rhs, wh)
    }
    _ => {
      let pat = self.parse_pat()
      let rhs = self.parse_rhs(Eq)
      let wh = if self.eat(KwWhere) {
        self.parse_decl_block()
      } else {
        []
      }
      PatBind(pat, rhs, wh)
    }
  }
}

///|
pub struct ParseOutcome {
  hs_mod : HsModule
  vopen_count : Int
  vsemi_count : Int
  vclose_count : Int
  max_layout_depth : Int
  expr_nodes : Int
  pat_nodes : Int
  error_count : Int
  ast_hash : UInt64
}

///|
pub fn parse_haskell_module(src : String) -> ParseOutcome {
  let phys = lex_physical(src)
  let lstats = apply_haskell_layout(phys)
  let p : Parser = {
    toks: lstats.tokens,
    pos: 0,
    error_count: 0,
    expr_nodes: 0,
    pat_nodes: 0,
  }

  let mut mod_name = "Main"
  if p.eat(KwModule) {
    match p.advance() {
      ConId(n) => mod_name = n
      _ => ()
    }
    // Optional export list `( ... )`
    if p.eat(LParen) {
      let mut depth = 1
      while depth > 0 && p.peek() != Eof {
        match p.advance() {
          LParen => depth += 1
          RParen => depth -= 1
          _ => ()
        }
      }
    }
    let _ = p.eat(KwWhere)
  }

  let imports : Array[String] = []
  let decls : Array[HsDecl] = []

  if p.eat_open_brace() {
    while !p.is_close_brace() && p.peek() != Eof {
      p.skip_semis()
      if p.is_close_brace() || p.peek() == Eof {
        break
      }
      if p.eat(KwImport) {
        match p.advance() {
          ConId(imp) => imports.push(imp)
          _ => ()
        }
        while !p.is_semi() && !p.is_close_brace() && p.peek() != Eof {
          let _ = p.advance()
        }
      } else {
        decls.push(p.parse_decl())
      }
      p.skip_semis()
    }
    let _ = p.eat_close_brace()
  }

  let hs_mod : HsModule = { name: mod_name, imports, decls }
  let ast_hash = hash_module(hs_mod)
  {
    hs_mod,
    vopen_count: lstats.vopen_count,
    vsemi_count: lstats.vsemi_count,
    vclose_count: lstats.vclose_count,
    max_layout_depth: lstats.max_depth,
    expr_nodes: p.expr_nodes,
    pat_nodes: p.pat_nodes,
    error_count: p.error_count,
    ast_hash,
  }
}
