// Full recursive-descent CEL parser with macro expansion for has, all, exists, exists_one, filter, map

priv suberror CelParseError {
  UnexpectedToken(Int, String)
  InvalidMacro(Int, String)
}

priv struct Parser {
  tokens : Array[Token]
  mut idx : Int
}

fn Parser::new(tokens : Array[Token]) -> Parser {
  { tokens, idx: 0 }
}

fn Parser::peek(self : Parser) -> Token {
  if self.idx < self.tokens.length() {
    self.tokens[self.idx]
  } else {
    { kind: TokEof, pos: -1 }
  }
}

fn Parser::peek_next(self : Parser) -> Token {
  if self.idx + 1 < self.tokens.length() {
    self.tokens[self.idx + 1]
  } else {
    { kind: TokEof, pos: -1 }
  }
}

fn Parser::advance(self : Parser) -> Token {
  let t = self.peek()
  if self.idx < self.tokens.length() {
    self.idx = self.idx + 1
  }
  t
}

fn Parser::expect_rparen(self : Parser) -> Unit raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokRParen => ()
    _ => raise UnexpectedToken(t.pos, "expected ')'")
  }
}

fn Parser::expect_rbracket(self : Parser) -> Unit raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokRBracket => ()
    _ => raise UnexpectedToken(t.pos, "expected ']'")
  }
}

fn Parser::expect_rbrace(self : Parser) -> Unit raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokRBrace => ()
    _ => raise UnexpectedToken(t.pos, "expected '}'")
  }
}

fn Parser::expect_colon(self : Parser) -> Unit raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokColon => ()
    _ => raise UnexpectedToken(t.pos, "expected ':'")
  }
}

fn Parser::expect_ident(self : Parser) -> String raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokIdent(s) => s
    _ => raise UnexpectedToken(t.pos, "expected identifier")
  }
}

fn parse_cel(src : String) -> CelExpr raise {
  let lex = Lexer::new(src)
  let toks = lex.tokenize()
  let p = Parser::new(toks)
  let expr = p.parse_expr()
  match p.peek().kind {
    TokEof => expr
    _ => raise UnexpectedToken(p.peek().pos, "trailing tokens")
  }
}

fn Parser::parse_expr(self : Parser) -> CelExpr raise CelParseError {
  let cond = self.parse_or()
  match self.peek().kind {
    TokQuestion => {
      let _ = self.advance()
      let then_e = self.parse_or()
      self.expect_colon()
      let else_e = self.parse_expr()
      ETernary(cond, then_e, else_e)
    }
    _ => cond
  }
}

fn Parser::parse_or(self : Parser) -> CelExpr raise CelParseError {
  let mut left = self.parse_and()
  while true {
    match self.peek().kind {
      TokOr => {
        let _ = self.advance()
        let right = self.parse_and()
        left = EBinary(OpOr, left, right)
      }
      _ => break
    }
  }
  left
}

fn Parser::parse_and(self : Parser) -> CelExpr raise CelParseError {
  let mut left = self.parse_relation()
  while true {
    match self.peek().kind {
      TokAnd => {
        let _ = self.advance()
        let right = self.parse_relation()
        left = EBinary(OpAnd, left, right)
      }
      _ => break
    }
  }
  left
}

fn Parser::parse_relation(self : Parser) -> CelExpr raise CelParseError {
  let mut left = self.parse_add()
  while true {
    let op : BinOp? = match self.peek().kind {
      TokEq => Some(OpEq)
      TokNe => Some(OpNe)
      TokLt => Some(OpLt)
      TokLe => Some(OpLe)
      TokGt => Some(OpGt)
      TokGe => Some(OpGe)
      TokIn => Some(OpIn)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.advance()
        let right = self.parse_add()
        left = EBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn Parser::parse_add(self : Parser) -> CelExpr raise CelParseError {
  let mut left = self.parse_mul()
  while true {
    let op : BinOp? = match self.peek().kind {
      TokPlus => Some(OpAdd)
      TokMinus => Some(OpSub)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.advance()
        let right = self.parse_mul()
        left = EBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn Parser::parse_mul(self : Parser) -> CelExpr raise CelParseError {
  let mut left = self.parse_unary()
  while true {
    let op : BinOp? = match self.peek().kind {
      TokStar => Some(OpMul)
      TokSlash => Some(OpDiv)
      TokPercent => Some(OpMod)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.advance()
        let right = self.parse_unary()
        left = EBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn Parser::parse_unary(self : Parser) -> CelExpr raise CelParseError {
  match self.peek().kind {
    TokBang => {
      let _ = self.advance()
      EUnary(OpNot, self.parse_unary())
    }
    TokMinus => {
      let _ = self.advance()
      EUnary(OpNeg, self.parse_unary())
    }
    _ => self.parse_member()
  }
}

fn Parser::parse_arg_list(self : Parser) -> Array[CelExpr] raise CelParseError {
  let args : Array[CelExpr] = []
  match self.peek().kind {
    TokRParen => {
      let _ = self.advance()
      return args
    }
    _ => ()
  }
  while true {
    args.push(self.parse_expr())
    match self.peek().kind {
      TokComma => {
        let _ = self.advance()
        match self.peek().kind {
          TokRParen => {
            let _ = self.advance()
            break
          }
          _ => ()
        }
      }
      TokRParen => {
        let _ = self.advance()
        break
      }
      _ => raise UnexpectedToken(self.peek().pos, "expected ',' or ')'")
    }
  }
  args
}

fn extract_ident_name(e : CelExpr, pos : Int) -> String raise CelParseError {
  match e {
    EIdent(name) => name
    _ => raise InvalidMacro(pos, "macro iteration variable must be an identifier")
  }
}

fn Parser::parse_member(self : Parser) -> CelExpr raise CelParseError {
  let mut expr = self.parse_primary()
  while true {
    match self.peek().kind {
      TokDot => {
        let dot_pos = self.advance().pos
        let field = self.expect_ident()
        match self.peek().kind {
          TokLParen => {
            let _ = self.advance()
            let args = self.parse_arg_list()
            // Expand CEL comprehension macros: all, exists, exists_one, filter, map
            match field {
              "all" => {
                if args.length() != 2 {
                  raise InvalidMacro(dot_pos, "all() requires 2 arguments")
                }
                let v = extract_ident_name(args[0], dot_pos)
                expr = EComprehension(CompAll, expr, v, args[1], None)
              }
              "exists" => {
                if args.length() != 2 {
                  raise InvalidMacro(dot_pos, "exists() requires 2 arguments")
                }
                let v = extract_ident_name(args[0], dot_pos)
                expr = EComprehension(CompExists, expr, v, args[1], None)
              }
              "exists_one" => {
                if args.length() != 2 {
                  raise InvalidMacro(dot_pos, "exists_one() requires 2 arguments")
                }
                let v = extract_ident_name(args[0], dot_pos)
                expr = EComprehension(CompExistsOne, expr, v, args[1], None)
              }
              "filter" => {
                if args.length() != 2 {
                  raise InvalidMacro(dot_pos, "filter() requires 2 arguments")
                }
                let v = extract_ident_name(args[0], dot_pos)
                expr = EComprehension(CompFilter, expr, v, args[1], None)
              }
              "map" => {
                if args.length() == 2 {
                  let v = extract_ident_name(args[0], dot_pos)
                  expr = EComprehension(CompMap, expr, v, args[1], None)
                } else if args.length() == 3 {
                  let v = extract_ident_name(args[0], dot_pos)
                  expr = EComprehension(CompMap, expr, v, args[1], Some(args[2]))
                } else {
                  raise InvalidMacro(dot_pos, "map() requires 2 or 3 arguments")
                }
              }
              _ => expr = EMethodCall(expr, field, args)
            }
          }
          _ => expr = ESelect(expr, field, false)
        }
      }
      TokLBracket => {
        let _ = self.advance()
        let idx = self.parse_expr()
        self.expect_rbracket()
        expr = EIndex(expr, idx)
      }
      _ => break
    }
  }
  expr
}

fn Parser::parse_primary(self : Parser) -> CelExpr raise CelParseError {
  let t = self.advance()
  match t.kind {
    TokNull => ELitNull
    TokBool(b) => ELitBool(b)
    TokInt(n) => ELitInt(n)
    TokUint(u) => ELitUint(u)
    TokDouble(d) => ELitDouble(d)
    TokString(s) => ELitString(s)
    TokBytes(bs) => ELitBytes(bs)
    TokLParen => {
      let inner = self.parse_expr()
      self.expect_rparen()
      inner
    }
    TokLBracket => {
      let elems : Array[CelExpr] = []
      match self.peek().kind {
        TokRBracket => {
          let _ = self.advance()
          return EList(elems)
        }
        _ => ()
      }
      while true {
        elems.push(self.parse_expr())
        match self.peek().kind {
          TokComma => {
            let _ = self.advance()
            match self.peek().kind {
              TokRBracket => {
                let _ = self.advance()
                break
              }
              _ => ()
            }
          }
          TokRBracket => {
            let _ = self.advance()
            break
          }
          _ => raise UnexpectedToken(self.peek().pos, "expected ',' or ']'")
        }
      }
      EList(elems)
    }
    TokLBrace => {
      let entries : Array[(CelExpr, CelExpr)] = []
      match self.peek().kind {
        TokRBrace => {
          let _ = self.advance()
          return EMap(entries)
        }
        _ => ()
      }
      while true {
        let k = self.parse_expr()
        self.expect_colon()
        let v = self.parse_expr()
        entries.push((k, v))
        match self.peek().kind {
          TokComma => {
            let _ = self.advance()
            match self.peek().kind {
              TokRBrace => {
                let _ = self.advance()
                break
              }
              _ => ()
            }
          }
          TokRBrace => {
            let _ = self.advance()
            break
          }
          _ => raise UnexpectedToken(self.peek().pos, "expected ',' or '}'")
        }
      }
      EMap(entries)
    }
    TokIdent(name) => {
      match self.peek().kind {
        TokLParen => {
          let _ = self.advance()
          let args = self.parse_arg_list()
          // Expand has(target.field) macro
          if name == "has" {
            if args.length() != 1 {
              raise InvalidMacro(t.pos, "has() requires exactly 1 argument")
            }
            match args[0] {
              ESelect(target, field, _) => ESelect(target, field, true)
              _ => raise InvalidMacro(t.pos, "has() argument must be a field selection")
            }
          } else {
            ECall(name, args)
          }
        }
        TokLBrace => {
          // Message literal: TypeName{ field: expr, ... }
          let _ = self.advance()
          let fields : Array[(String, CelExpr)] = []
          match self.peek().kind {
            TokRBrace => {
              let _ = self.advance()
              return EMessage(name, fields)
            }
            _ => ()
          }
          while true {
            let fname = self.expect_ident()
            self.expect_colon()
            let fval = self.parse_expr()
            fields.push((fname, fval))
            match self.peek().kind {
              TokComma => {
                let _ = self.advance()
                match self.peek().kind {
                  TokRBrace => {
                    let _ = self.advance()
                    break
                  }
                  _ => ()
                }
              }
              TokRBrace => {
                let _ = self.advance()
                break
              }
              _ => raise UnexpectedToken(self.peek().pos, "expected ',' or '}'")
            }
          }
          EMessage(name, fields)
        }
        _ => EIdent(name)
      }
    }
    _ => raise UnexpectedToken(t.pos, "unexpected token in primary expression")
  }
}
