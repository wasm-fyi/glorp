// Grammar ATN Builder & Adaptive ALL(*) Parser Driver

priv struct GrammarBundle {
  atn : ATN
  rule_stmt : Int
  rule_expr : Int
  rule_type : Int
  rule_postfix : Int
  dec_stmt : Int
  dec_paren_expr : Int
  dec_angle_or_cmp : Int
  dec_postfix_loop : Int
  dec_if_else : Int
}

fn build_allstar_grammar() -> GrammarBundle {
  let atn = ATN::new()

  // Rules:
  // 0: stmt -> let_decl | fn_decl | struct_decl | if_stmt | return_stmt | expr_stmt
  // 1: expr -> primary postfix_loop (binop expr)*
  // 2: type_ref -> IDENT ('<' type_ref (',' type_ref)* '>')?
  // 3: postfix_loop -> ( '(' args ')' | '.' IDENT | '[' expr ']' | '<' type_ref '>' '(' args ')' )*
  let (rule_stmt, stmt_start, stmt_stop) = atn.add_rule()
  let (rule_expr, expr_start, expr_stop) = atn.add_rule()
  let (rule_type, type_start, type_stop) = atn.add_rule()
  let (rule_postfix, post_start, post_stop) = atn.add_rule()

  // --- Rule 0: stmt ---
  let (dec_stmt, stmt_dec_st) = atn.add_decision(rule_stmt, false)
  atn.add_trans(stmt_start, Epsilon(stmt_dec_st))
  // Alt 1: let IDENT ... ;
  let s_let1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, Atom(TOK_KW_LET, s_let1))
  atn.add_trans(s_let1, Epsilon(stmt_stop))
  // Alt 2: fn IDENT ...
  let s_fn1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, Atom(TOK_KW_FN, s_fn1))
  atn.add_trans(s_fn1, Epsilon(stmt_stop))
  // Alt 3: struct IDENT ...
  let s_st1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, Atom(TOK_KW_STRUCT, s_st1))
  atn.add_trans(s_st1, Epsilon(stmt_stop))
  // Alt 4: if ( expr ) ...
  let s_if1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, Atom(TOK_KW_IF, s_if1))
  atn.add_trans(s_if1, Epsilon(stmt_stop))
  // Alt 5: return expr? ;
  let s_ret1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, Atom(TOK_KW_RETURN, s_ret1))
  atn.add_trans(s_ret1, Epsilon(stmt_stop))
  // Alt 6: expr ;
  let s_ex1 = atn.add_state(rule_stmt, Basic)
  atn.add_trans(stmt_dec_st, RuleTrans(rule_expr, 0, s_ex1, expr_start))
  atn.add_trans(s_ex1, Epsilon(stmt_stop))

  // --- Decision: paren_expr (arbitrary lookahead for Lambda vs Cast vs Grouped Expr) ---
  // Alt 1 (Lambda): '(' (IDENT (':' type_ref)? (',' IDENT (':' type_ref)?)*)? ')' '=>'
  // Alt 2 (Cast):   '(' type_ref ')' (IDENT | INT | STR | '(')
  // Alt 3 (Group):  '(' expr ')'
  let (dec_paren_expr, paren_dec) = atn.add_decision(rule_expr, false)
  // Alt 1: Lambda
  let p_lam0 = atn.add_state(rule_expr, Basic)
  let p_lam_params = atn.add_state(rule_expr, Basic)
  let p_lam_id = atn.add_state(rule_expr, Basic)
  let p_lam_col = atn.add_state(rule_expr, Basic)
  let p_lam_rp = atn.add_state(rule_expr, Basic)
  let p_lam_done = atn.add_state(rule_expr, Basic)
  atn.add_trans(paren_dec, Atom(TOK_LPAREN, p_lam0))
  atn.add_trans(p_lam0, Atom(TOK_RPAREN, p_lam_rp))
  atn.add_trans(p_lam0, Atom(TOK_IDENT, p_lam_params))
  atn.add_trans(p_lam_params, Atom(TOK_COMMA, p_lam_id))
  atn.add_trans(p_lam_id, Atom(TOK_IDENT, p_lam_params))
  atn.add_trans(p_lam_params, Atom(TOK_COLON, p_lam_col))
  atn.add_trans(p_lam_col, RuleTrans(rule_type, 0, p_lam_params, type_start))
  atn.add_trans(p_lam_params, Atom(TOK_RPAREN, p_lam_rp))
  atn.add_trans(p_lam_rp, Atom(TOK_FAT_ARROW, p_lam_done))
  atn.add_trans(p_lam_done, Epsilon(expr_stop))

  // Alt 2: Cast '(' type_ref ')' atom
  let p_cast0 = atn.add_state(rule_expr, Basic)
  let p_cast1 = atn.add_state(rule_expr, Basic)
  let p_cast2 = atn.add_state(rule_expr, Basic)
  let p_cast3 = atn.add_state(rule_expr, Basic)
  atn.add_trans(paren_dec, Atom(TOK_LPAREN, p_cast0))
  atn.add_trans(p_cast0, RuleTrans(rule_type, 0, p_cast1, type_start))
  atn.add_trans(p_cast1, Atom(TOK_RPAREN, p_cast2))
  let cast_follow = tok_mask(TOK_IDENT) | tok_mask(TOK_INT) | tok_mask(TOK_STR) | tok_mask(TOK_LPAREN) | tok_mask(TOK_KW_TRUE) | tok_mask(TOK_KW_FALSE)
  atn.add_trans(p_cast2, Set(cast_follow, p_cast3))
  atn.add_trans(p_cast3, Epsilon(expr_stop))

  // Alt 3: Grouped expr '(' expr ')'
  let p_grp0 = atn.add_state(rule_expr, Basic)
  let p_grp1 = atn.add_state(rule_expr, Basic)
  let p_grp2 = atn.add_state(rule_expr, Basic)
  atn.add_trans(paren_dec, Atom(TOK_LPAREN, p_grp0))
  atn.add_trans(p_grp0, RuleTrans(rule_expr, 0, p_grp1, expr_start))
  atn.add_trans(p_grp1, Atom(TOK_RPAREN, p_grp2))
  atn.add_trans(p_grp2, Epsilon(expr_stop))

  // --- Rule 1: expr ---
  let e_prim = atn.add_state(rule_expr, Basic)
  let e_post = atn.add_state(rule_expr, Basic)
  let atom_mask = tok_mask(TOK_IDENT) | tok_mask(TOK_INT) | tok_mask(TOK_STR) | tok_mask(TOK_KW_TRUE) | tok_mask(TOK_KW_FALSE)
  atn.add_trans(expr_start, Set(atom_mask, e_prim))
  atn.add_trans(expr_start, Epsilon(paren_dec))
  atn.add_trans(e_prim, RuleTrans(rule_postfix, 0, e_post, post_start))
  // Optional binary operator continuation
  let bin_mask = tok_mask(TOK_PLUS) | tok_mask(TOK_MINUS) | tok_mask(TOK_STAR) | tok_mask(TOK_SLASH) | tok_mask(TOK_EQEQ) | tok_mask(TOK_LANGLE) | tok_mask(TOK_RANGLE)
  let e_bin = atn.add_state(rule_expr, Basic)
  atn.add_trans(e_post, Set(bin_mask, e_bin))
  atn.add_trans(e_bin, Epsilon(expr_start))
  atn.add_trans(e_post, Epsilon(expr_stop))

  // --- Rule 2: type_ref -> IDENT ('<' type_ref (',' type_ref)* '>')? ---
  let t_id = atn.add_state(rule_type, Basic)
  let t_la = atn.add_state(rule_type, Basic)
  let t_arg = atn.add_state(rule_type, Basic)
  let t_ra = atn.add_state(rule_type, Basic)
  atn.add_trans(type_start, Atom(TOK_IDENT, t_id))
  atn.add_trans(t_id, Epsilon(type_stop))
  atn.add_trans(t_id, Atom(TOK_LANGLE, t_la))
  atn.add_trans(t_la, RuleTrans(rule_type, 0, t_arg, type_start))
  atn.add_trans(t_arg, Atom(TOK_COMMA, t_la))
  atn.add_trans(t_arg, Atom(TOK_RANGLE, t_ra))
  atn.add_trans(t_ra, Epsilon(type_stop))

  // --- Decision: angle_or_cmp (Generic Type Args '<...>(' vs Less-Than Comparison '<') ---
  let (dec_angle_or_cmp, ang_dec) = atn.add_decision(rule_postfix, false)
  // Alt 1: Generic call '<' type_ref (',' type_ref)* '>' '('
  let a_gen0 = atn.add_state(rule_postfix, Basic)
  let a_gen1 = atn.add_state(rule_postfix, Basic)
  let a_gen2 = atn.add_state(rule_postfix, Basic)
  let a_gen3 = atn.add_state(rule_postfix, Basic)
  atn.add_trans(ang_dec, Atom(TOK_LANGLE, a_gen0))
  atn.add_trans(a_gen0, RuleTrans(rule_type, 0, a_gen1, type_start))
  atn.add_trans(a_gen1, Atom(TOK_COMMA, a_gen0))
  atn.add_trans(a_gen1, Atom(TOK_RANGLE, a_gen2))
  atn.add_trans(a_gen2, Atom(TOK_LPAREN, a_gen3))
  atn.add_trans(a_gen3, Epsilon(post_stop))
  // Alt 2: Less-than comparison '<' expr
  let a_cmp0 = atn.add_state(rule_postfix, Basic)
  let a_cmp1 = atn.add_state(rule_postfix, Basic)
  atn.add_trans(ang_dec, Atom(TOK_LANGLE, a_cmp0))
  atn.add_trans(a_cmp0, RuleTrans(rule_expr, 0, a_cmp1, expr_start))
  atn.add_trans(a_cmp1, Epsilon(post_stop))

  // --- Rule 3: postfix_loop ---
  let (dec_postfix_loop, post_dec) = atn.add_decision(rule_postfix, false)
  atn.add_trans(post_start, Epsilon(post_dec))
  // Alt 1: '(' call
  let po_call = atn.add_state(rule_postfix, Basic)
  atn.add_trans(post_dec, Atom(TOK_LPAREN, po_call))
  atn.add_trans(po_call, Epsilon(post_stop))
  // Alt 2: '.' member
  let po_dot = atn.add_state(rule_postfix, Basic)
  atn.add_trans(post_dec, Atom(TOK_DOT, po_dot))
  atn.add_trans(po_dot, Epsilon(post_stop))
  // Alt 3: '[' index
  let po_idx = atn.add_state(rule_postfix, Basic)
  atn.add_trans(post_dec, Atom(TOK_LBRACK, po_idx))
  atn.add_trans(po_idx, Epsilon(post_stop))
  // Alt 4: '<' generic call
  let po_gen = atn.add_state(rule_postfix, Basic)
  atn.add_trans(post_dec, Atom(TOK_LANGLE, po_gen))
  atn.add_trans(po_gen, Epsilon(post_stop))
  // Alt 5: exit postfix
  let post_follow = tok_mask(TOK_SEMI) | tok_mask(TOK_RPAREN) | tok_mask(TOK_COMMA) | tok_mask(TOK_RBRACE) | tok_mask(TOK_RBRACK) | tok_mask(TOK_PLUS) | tok_mask(TOK_MINUS) | tok_mask(TOK_STAR) | tok_mask(TOK_EOF)
  let po_exit = atn.add_state(rule_postfix, Basic)
  atn.add_trans(post_dec, Set(post_follow, po_exit))
  atn.add_trans(po_exit, Epsilon(post_stop))

  // --- Decision: if_else (dangling else resolution) ---
  let (dec_if_else, ie_dec) = atn.add_decision(rule_stmt, false)
  let ie_else = atn.add_state(rule_stmt, Basic)
  let ie_end = atn.add_state(rule_stmt, Basic)
  atn.add_trans(ie_dec, Atom(TOK_KW_ELSE, ie_else))
  atn.add_trans(ie_else, Epsilon(stmt_stop))
  let ie_follow = tok_mask(TOK_EOF) | tok_mask(TOK_RBRACE) | tok_mask(TOK_KW_LET) | tok_mask(TOK_KW_FN) | tok_mask(TOK_KW_RETURN) | tok_mask(TOK_IDENT)
  atn.add_trans(ie_dec, Set(ie_follow, ie_end))
  atn.add_trans(ie_end, Epsilon(stmt_stop))

  {
    atn,
    rule_stmt,
    rule_expr,
    rule_type,
    rule_postfix,
    dec_stmt,
    dec_paren_expr,
    dec_angle_or_cmp,
    dec_postfix_loop,
    dec_if_else,
  }
}

priv struct ParseEnv {
  gram : GrammarBundle
  dfas : Array[DecisionDFA]
  tokens : Array[Token]
  mut pos : Int
  tel : SimTelemetry
  mut ast_nodes : Int
  mut decision_hash : UInt64
}

fn ParseEnv::peek(self : ParseEnv) -> Int {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos].kind
  } else {
    TOK_EOF
  }
}

fn ParseEnv::consume(self : ParseEnv) -> Token {
  let t = if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    { kind: TOK_EOF, lexeme: "", line: 0, col: 0 }
  }
  if self.pos < self.tokens.length() {
    self.pos = self.pos + 1
    self.decision_hash = (self.decision_hash ^ (t.line * 131 + t.col + t.lexeme.length()).to_uint64()) * 0x100000001B3UL
  }
  t
}

fn ParseEnv::expect(self : ParseEnv, kind : Int) -> Unit {
  if self.peek() == kind {
    let _ = self.consume()
  }
}

fn ParseEnv::predict(self : ParseEnv, dec_id : Int, outer_ctx : PredictionContext) -> Int {
  let alt = adaptive_predict(self.gram.atn, self.dfas, dec_id, self.tokens, self.pos, outer_ctx, self.tel)
  self.decision_hash = (self.decision_hash ^ ((dec_id * 31 + alt).to_uint64())) * 0x100000001B3UL
  alt
}

fn ParseEnv::parse_type_ref(self : ParseEnv) -> Unit {
  self.ast_nodes = self.ast_nodes + 1
  let _ = self.consume() // IDENT
  if self.peek() == TOK_LANGLE {
    let _ = self.consume()
    self.parse_type_ref()
    while self.peek() == TOK_COMMA {
      let _ = self.consume()
      self.parse_type_ref()
    }
    self.expect(TOK_RANGLE)
  }
}

fn ParseEnv::parse_expr(self : ParseEnv, outer_ctx : PredictionContext, depth : Int) -> Unit {
  if depth > 40 {
    let _ = self.consume()
    return
  }
  self.ast_nodes = self.ast_nodes + 1
  let k = self.peek()
  if k == TOK_LPAREN {
    let alt = self.predict(self.gram.dec_paren_expr, outer_ctx)
    if alt == 1 {
      // Lambda: (params) => expr
      let _ = self.consume() // '('
      while self.peek() != TOK_RPAREN && self.peek() != TOK_EOF {
        let _ = self.consume()
        if self.peek() == TOK_COLON {
          let _ = self.consume()
          self.parse_type_ref()
        }
        if self.peek() == TOK_COMMA {
          let _ = self.consume()
        } else {
          break
        }
      }
      self.expect(TOK_RPAREN)
      self.expect(TOK_FAT_ARROW)
      self.parse_expr(outer_ctx, depth + 1)
    } else if alt == 2 {
      // Cast: (Type<...>) expr
      let _ = self.consume() // '('
      self.parse_type_ref()
      self.expect(TOK_RPAREN)
      self.parse_expr(outer_ctx, depth + 1)
    } else {
      // Grouped: (expr)
      let _ = self.consume()
      self.parse_expr(outer_ctx, depth + 1)
      self.expect(TOK_RPAREN)
    }
  } else {
    let _ = self.consume()
  }

  // Postfix loop
  let mut steps = 0
  while steps < 16 {
    steps = steps + 1
    let pk = self.peek()
    if pk == TOK_LPAREN {
      let _ = self.consume()
      while self.peek() != TOK_RPAREN && self.peek() != TOK_EOF {
        self.parse_expr(outer_ctx, depth + 1)
        if self.peek() == TOK_COMMA {
          let _ = self.consume()
        } else {
          break
        }
      }
      self.expect(TOK_RPAREN)
      self.ast_nodes = self.ast_nodes + 1
    } else if pk == TOK_DOT {
      let _ = self.consume()
      let _ = self.consume()
      self.ast_nodes = self.ast_nodes + 1
    } else if pk == TOK_LBRACK {
      let _ = self.consume()
      self.parse_expr(outer_ctx, depth + 1)
      self.expect(TOK_RBRACK)
      self.ast_nodes = self.ast_nodes + 1
    } else if pk == TOK_LANGLE {
      let ang_alt = self.predict(self.gram.dec_angle_or_cmp, outer_ctx)
      if ang_alt == 1 {
        let _ = self.consume() // '<'
        self.parse_type_ref()
        while self.peek() == TOK_COMMA {
          let _ = self.consume()
          self.parse_type_ref()
        }
        self.expect(TOK_RANGLE)
        self.ast_nodes = self.ast_nodes + 1
      } else {
        break
      }
    } else {
      break
    }
  }

  // Binary operator continuation
  let bk = self.peek()
  if bk == TOK_PLUS || bk == TOK_MINUS || bk == TOK_STAR || bk == TOK_SLASH || bk == TOK_EQEQ || bk == TOK_LANGLE || bk == TOK_RANGLE {
    let _ = self.consume()
    self.parse_expr(outer_ctx, depth + 1)
  }
}

fn ParseEnv::parse_block(self : ParseEnv, outer_ctx : PredictionContext, depth : Int) -> Unit {
  self.expect(TOK_LBRACE)
  while self.peek() != TOK_RBRACE && self.peek() != TOK_EOF {
    self.parse_stmt(outer_ctx, depth + 1)
  }
  self.expect(TOK_RBRACE)
}

fn ParseEnv::parse_stmt(self : ParseEnv, outer_ctx : PredictionContext, depth : Int) -> Unit {
  if depth > 40 || self.peek() == TOK_EOF {
    return
  }
  self.ast_nodes = self.ast_nodes + 1
  let alt = self.predict(self.gram.dec_stmt, outer_ctx)
  if alt == 1 {
    // let x: Type = expr;
    let _ = self.consume()
    let _ = self.consume()
    if self.peek() == TOK_COLON {
      let _ = self.consume()
      self.parse_type_ref()
    }
    if self.peek() == TOK_EQ {
      let _ = self.consume()
      self.parse_expr(outer_ctx, depth + 1)
    }
    self.expect(TOK_SEMI)
  } else if alt == 2 {
    // fn name(params) -> Type { ... }
    let _ = self.consume()
    let _ = self.consume()
    self.expect(TOK_LPAREN)
    while self.peek() != TOK_RPAREN && self.peek() != TOK_EOF {
      let _ = self.consume()
      if self.peek() == TOK_COLON {
        let _ = self.consume()
        self.parse_type_ref()
      }
      if self.peek() == TOK_COMMA {
        let _ = self.consume()
      } else {
        break
      }
    }
    self.expect(TOK_RPAREN)
    if self.peek() == TOK_ARROW {
      let _ = self.consume()
      self.parse_type_ref()
    }
    self.parse_block(outer_ctx, depth + 1)
  } else if alt == 3 {
    // struct Name { field: Type, ... }
    let _ = self.consume()
    let _ = self.consume()
    self.expect(TOK_LBRACE)
    while self.peek() != TOK_RBRACE && self.peek() != TOK_EOF {
      let _ = self.consume()
      if self.peek() == TOK_COLON {
        let _ = self.consume()
        self.parse_type_ref()
      }
      if self.peek() == TOK_COMMA {
        let _ = self.consume()
      } else {
        break
      }
    }
    self.expect(TOK_RBRACE)
  } else if alt == 4 {
    // if (expr) { ... } (else { ... })?
    let _ = self.consume()
    self.expect(TOK_LPAREN)
    self.parse_expr(outer_ctx, depth + 1)
    self.expect(TOK_RPAREN)
    self.parse_block(outer_ctx, depth + 1)
    let ie = self.predict(self.gram.dec_if_else, outer_ctx)
    if ie == 1 && self.peek() == TOK_KW_ELSE {
      let _ = self.consume()
      self.parse_block(outer_ctx, depth + 1)
    }
  } else if alt == 5 {
    // return expr?;
    let _ = self.consume()
    if self.peek() != TOK_SEMI {
      self.parse_expr(outer_ctx, depth + 1)
    }
    self.expect(TOK_SEMI)
  } else {
    // expr ;
    self.parse_expr(outer_ctx, depth + 1)
    self.expect(TOK_SEMI)
  }
}

fn parse_program(gram : GrammarBundle, dfas : Array[DecisionDFA], src : String, tel : SimTelemetry) -> (Int, UInt64) {
  let tokens = tokenize(src)
  let outer_ctx = make_singleton(Empty, gram.atn.rule_to_stop[gram.rule_stmt])
  let env : ParseEnv = {
    gram,
    dfas,
    tokens,
    pos: 0,
    tel,
    ast_nodes: 0,
    decision_hash: 0xCBF29CE484222325UL,
  }
  while env.peek() != TOK_EOF {
    let prev = env.pos
    env.parse_stmt(outer_ctx, 0)
    if env.pos == prev {
      let _ = env.consume()
    }
  }
  (env.ast_nodes, env.decision_hash)
}
