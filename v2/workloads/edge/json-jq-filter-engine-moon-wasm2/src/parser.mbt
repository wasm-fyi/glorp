// Full recursive-descent jq parser supporting pipes, commas, alternatives,
// def functions, reduce/foreach, try/catch, if/elif/else, object shorthand, and string interpolation

priv struct JqParser {
  toks : Array[JqTok]
  mut idx : Int
}

fn JqParser::new(toks : Array[JqTok]) -> JqParser {
  { toks, idx: 0 }
}

fn JqParser::peek(self : JqParser) -> JqTok {
  if self.idx < self.toks.length() {
    self.toks[self.idx]
  } else {
    { kind: TEof, pos: -1 }
  }
}

fn JqParser::adv(self : JqParser) -> JqTok {
  let t = self.peek()
  if self.idx < self.toks.length() {
    self.idx = self.idx + 1
  }
  t
}

fn parse_jq(src : String) -> JqFilter raise JqError {
  let lex = JqLexer::new(src)
  let toks = lex.tokenize()
  let p = JqParser::new(toks)
  let expr = p.parse_pipe()
  match p.peek().kind {
    TEof => expr
    _ => raise ParseErr(p.peek().pos, "trailing tokens in jq filter")
  }
}

fn JqParser::parse_pipe(self : JqParser) -> JqFilter raise JqError {
  match self.peek().kind {
    KDef => {
      let _ = self.adv()
      let name = match self.adv().kind {
        TIdent(s) => s
        _ => raise ParseErr(self.peek().pos, "expected function name after def")
      }
      let params : Array[String] = []
      match self.peek().kind {
        TLParen => {
          let _ = self.adv()
          match self.peek().kind {
            TRParen => {
              let _ = self.adv()
            }
            _ =>
              while true {
                match self.adv().kind {
                  TIdent(pn) => params.push(pn)
                  TVar(vn) => params.push("$" + vn)
                  _ => raise ParseErr(self.peek().pos, "expected param name")
                }
                match self.peek().kind {
                  TSemi => {
                    let _ = self.adv()
                  }
                  TRParen => {
                    let _ = self.adv()
                    break
                  }
                  _ => raise ParseErr(self.peek().pos, "expected ';' or ')' in def params")
                }
              }
          }
        }
        _ => ()
      }
      match self.adv().kind {
        TColon => ()
        _ => raise ParseErr(self.peek().pos, "expected ':' after def header")
      }
      let body = self.parse_pipe()
      match self.adv().kind {
        TSemi => ()
        _ => raise ParseErr(self.peek().pos, "expected ';' after def body")
      }
      let next = self.parse_pipe()
      return FDef(name, params, body, next)
    }
    _ => ()
  }

  let left = self.parse_comma()
  match self.peek().kind {
    KAs => {
      let _ = self.adv()
      let vname = match self.adv().kind {
        TVar(v) => v
        _ => raise ParseErr(self.peek().pos, "expected $var after 'as'")
      }
      match self.adv().kind {
        TPipe => ()
        _ => raise ParseErr(self.peek().pos, "expected '|' after 'as $var'")
      }
      let body = self.parse_pipe()
      FAsBind(left, vname, body)
    }
    TPipe => {
      let _ = self.adv()
      let right = self.parse_pipe()
      FPipe(left, right)
    }
    _ => left
  }
}

fn JqParser::parse_comma(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_alt()
  while true {
    match self.peek().kind {
      TComma => {
        let _ = self.adv()
        let right = self.parse_alt()
        left = FComma(left, right)
      }
      _ => break
    }
  }
  left
}

// Parse a single expression stopping before ',' (used inside object values / args)
fn JqParser::parse_no_comma(self : JqParser) -> JqFilter raise JqError {
  let left = self.parse_alt()
  match self.peek().kind {
    TPipe => {
      let _ = self.adv()
      let right = self.parse_no_comma()
      FPipe(left, right)
    }
    _ => left
  }
}

fn JqParser::parse_alt(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_or()
  while true {
    match self.peek().kind {
      TAlt => {
        let _ = self.adv()
        let right = self.parse_or()
        left = FAlt(left, right)
      }
      _ => break
    }
  }
  left
}

fn JqParser::parse_or(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_and()
  while true {
    match self.peek().kind {
      KOr => {
        let _ = self.adv()
        let right = self.parse_and()
        left = FBinary(BOr, left, right)
      }
      _ => break
    }
  }
  left
}

fn JqParser::parse_and(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_cmp()
  while true {
    match self.peek().kind {
      KAnd => {
        let _ = self.adv()
        let right = self.parse_cmp()
        left = FBinary(BAnd, left, right)
      }
      _ => break
    }
  }
  left
}

fn JqParser::parse_cmp(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_add()
  while true {
    let op : JqBinOp? = match self.peek().kind {
      TEq => Some(BEq)
      TNe => Some(BNe)
      TLt => Some(BLt)
      TLe => Some(BLe)
      TGt => Some(BGt)
      TGe => Some(BGe)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.adv()
        let right = self.parse_add()
        left = FBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn JqParser::parse_add(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_mul()
  while true {
    let op : JqBinOp? = match self.peek().kind {
      TPlus => Some(BAdd)
      TMinus => Some(BSub)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.adv()
        let right = self.parse_mul()
        left = FBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn JqParser::parse_mul(self : JqParser) -> JqFilter raise JqError {
  let mut left = self.parse_unary()
  while true {
    let op : JqBinOp? = match self.peek().kind {
      TStar => Some(BMul)
      TSlash => Some(BDiv)
      TPercent => Some(BMod)
      _ => None
    }
    match op {
      Some(bop) => {
        let _ = self.adv()
        let right = self.parse_unary()
        left = FBinary(bop, left, right)
      }
      None => break
    }
  }
  left
}

fn JqParser::parse_unary(self : JqParser) -> JqFilter raise JqError {
  match self.peek().kind {
    TMinus => {
      let _ = self.adv()
      FNeg(self.parse_unary())
    }
    _ => self.parse_postfix()
  }
}

fn JqParser::parse_postfix(self : JqParser) -> JqFilter raise JqError {
  let mut expr = self.parse_primary()
  while true {
    match self.peek().kind {
      TDot => {
        let _ = self.adv()
        match self.peek().kind {
          TIdent(fname) => {
            let _ = self.adv()
            let opt = match self.peek().kind {
              TQuestion => {
                let _ = self.adv()
                true
              }
              _ => false
            }
            expr = FField(expr, fname, opt)
          }
          TStr(fname) => {
            let _ = self.adv()
            let opt = match self.peek().kind {
              TQuestion => {
                let _ = self.adv()
                true
              }
              _ => false
            }
            expr = FField(expr, fname, opt)
          }
          _ => raise ParseErr(self.peek().pos, "expected field name after '.'")
        }
      }
      TLBracket => {
        let _ = self.adv()
        match self.peek().kind {
          TRBracket => {
            // .[] iterator
            let _ = self.adv()
            let opt = match self.peek().kind {
              TQuestion => {
                let _ = self.adv()
                true
              }
              _ => false
            }
            expr = FIter(expr, opt)
          }
          TColon => {
            // .[:end]
            let _ = self.adv()
            let end_e : JqFilter? = match self.peek().kind {
              TRBracket => None
              _ => Some(self.parse_pipe())
            }
            match self.adv().kind {
              TRBracket => ()
              _ => raise ParseErr(self.peek().pos, "expected ']'")
            }
            let opt = match self.peek().kind {
              TQuestion => {
                let _ = self.adv()
                true
              }
              _ => false
            }
            expr = FSlice(expr, None, end_e, opt)
          }
          _ => {
            let first = self.parse_pipe()
            match self.peek().kind {
              TColon => {
                let _ = self.adv()
                let end_e : JqFilter? = match self.peek().kind {
                  TRBracket => None
                  _ => Some(self.parse_pipe())
                }
                match self.adv().kind {
                  TRBracket => ()
                  _ => raise ParseErr(self.peek().pos, "expected ']'")
                }
                let opt = match self.peek().kind {
                  TQuestion => {
                    let _ = self.adv()
                    true
                  }
                  _ => false
                }
                expr = FSlice(expr, Some(first), end_e, opt)
              }
              TRBracket => {
                let _ = self.adv()
                let opt = match self.peek().kind {
                  TQuestion => {
                    let _ = self.adv()
                    true
                  }
                  _ => false
                }
                expr = FIndex(expr, first, opt)
              }
              _ => raise ParseErr(self.peek().pos, "expected ':' or ']'")
            }
          }
        }
      }
      TQuestion => {
        let _ = self.adv()
        expr = FTryCatch(expr, None)
      }
      _ => break
    }
  }
  expr
}

fn JqParser::parse_if_tail(self : JqParser) -> JqFilter raise JqError {
  let cond = self.parse_pipe()
  match self.adv().kind {
    KThen => ()
    _ => raise ParseErr(self.peek().pos, "expected 'then'")
  }
  let then_b = self.parse_pipe()
  match self.peek().kind {
    KElif => {
      let _ = self.adv()
      let else_b = self.parse_if_tail()
      FIf(cond, then_b, else_b)
    }
    KElse => {
      let _ = self.adv()
      let else_b = self.parse_pipe()
      match self.adv().kind {
        KEnd => ()
        _ => raise ParseErr(self.peek().pos, "expected 'end'")
      }
      FIf(cond, then_b, else_b)
    }
    KEnd => {
      let _ = self.adv()
      FIf(cond, then_b, FIdentity)
    }
    _ => raise ParseErr(self.peek().pos, "expected 'elif', 'else', or 'end'")
  }
}

fn JqParser::parse_primary(self : JqParser) -> JqFilter raise JqError {
  let t = self.adv()
  match t.kind {
    TDot => {
      // Allow immediate .field or ."field" after leading dot
      match self.peek().kind {
        TIdent(fname) => {
          let _ = self.adv()
          let opt = match self.peek().kind {
            TQuestion => {
              let _ = self.adv()
              true
            }
            _ => false
          }
          FField(FIdentity, fname, opt)
        }
        TStr(fname) => {
          let _ = self.adv()
          let opt = match self.peek().kind {
            TQuestion => {
              let _ = self.adv()
              true
            }
            _ => false
          }
          FField(FIdentity, fname, opt)
        }
        _ => FIdentity
      }
    }
    TDotDot => FRecurse
    TNull => FLit(JNull)
    TBool(b) => FLit(JBool(b))
    TNum(n) => FLit(JNum(n))
    TStr(s) => FLit(JStr(s))
    TStrInterp(parts) => {
      let nodes : Array[InterpNode] = []
      for i = 0; i < parts.length(); i = i + 1 {
        match parts[i] {
          LitPart(s) => nodes.push(INLit(s))
          ExprPart(esrc) => nodes.push(INExpr(parse_jq(esrc)))
        }
      }
      FInterp(nodes)
    }
    TVar(v) => FVar(v)
    KNot => FNot
    TLParen => {
      let inner = self.parse_pipe()
      match self.adv().kind {
        TRParen => inner
        _ => raise ParseErr(self.peek().pos, "expected ')'")
      }
    }
    TLBracket =>
      match self.peek().kind {
        TRBracket => {
          let _ = self.adv()
          FArrayCons(None)
        }
        _ => {
          let inner = self.parse_pipe()
          match self.adv().kind {
            TRBracket => FArrayCons(Some(inner))
            _ => raise ParseErr(self.peek().pos, "expected ']'")
          }
        }
      }
    TLBrace => {
      let pairs : Array[(ObjKey, JqFilter)] = []
      match self.peek().kind {
        TRBrace => {
          let _ = self.adv()
          return FObjCons(pairs)
        }
        _ => ()
      }
      while true {
        match self.peek().kind {
          TLParen => {
            let _ = self.adv()
            let kexpr = self.parse_pipe()
            match self.adv().kind {
              TRParen => ()
              _ => raise ParseErr(self.peek().pos, "expected ')' in computed key")
            }
            match self.adv().kind {
              TColon => ()
              _ => raise ParseErr(self.peek().pos, "expected ':' after computed key")
            }
            let vexpr = self.parse_no_comma()
            pairs.push((ExprKey(kexpr), vexpr))
          }
          TStr(kname) => {
            let _ = self.adv()
            match self.peek().kind {
              TColon => {
                let _ = self.adv()
                let vexpr = self.parse_no_comma()
                pairs.push((StaticKey(kname), vexpr))
              }
              _ => pairs.push((StaticKey(kname), FField(FIdentity, kname, false)))
            }
          }
          TIdent(kname) => {
            let _ = self.adv()
            match self.peek().kind {
              TColon => {
                let _ = self.adv()
                let vexpr = self.parse_no_comma()
                pairs.push((StaticKey(kname), vexpr))
              }
              _ => pairs.push((StaticKey(kname), FField(FIdentity, kname, false)))
            }
          }
          TVar(vname) => {
            let _ = self.adv()
            pairs.push((StaticKey(vname), FVar(vname)))
          }
          _ => raise ParseErr(self.peek().pos, "expected object key")
        }
        match self.peek().kind {
          TComma => {
            let _ = self.adv()
            match self.peek().kind {
              TRBrace => {
                let _ = self.adv()
                break
              }
              _ => ()
            }
          }
          TRBrace => {
            let _ = self.adv()
            break
          }
          _ => raise ParseErr(self.peek().pos, "expected ',' or '}' in object")
        }
      }
      FObjCons(pairs)
    }
    KIf => self.parse_if_tail()
    KTry => {
      let body = self.parse_unary()
      match self.peek().kind {
        KCatch => {
          let _ = self.adv()
          let handler = self.parse_unary()
          FTryCatch(body, Some(handler))
        }
        _ => FTryCatch(body, None)
      }
    }
    KReduce => {
      let gen = self.parse_alt()
      match self.adv().kind {
        KAs => ()
        _ => raise ParseErr(self.peek().pos, "expected 'as' in reduce")
      }
      let vname = match self.adv().kind {
        TVar(v) => v
        _ => raise ParseErr(self.peek().pos, "expected $var in reduce")
      }
      match self.adv().kind {
        TLParen => ()
        _ => raise ParseErr(self.peek().pos, "expected '(' in reduce")
      }
      let init_e = self.parse_pipe()
      match self.adv().kind {
        TSemi => ()
        _ => raise ParseErr(self.peek().pos, "expected ';' in reduce")
      }
      let upd_e = self.parse_pipe()
      match self.adv().kind {
        TRParen => ()
        _ => raise ParseErr(self.peek().pos, "expected ')' in reduce")
      }
      FReduce(gen, vname, init_e, upd_e)
    }
    KForeach => {
      let gen = self.parse_alt()
      match self.adv().kind {
        KAs => ()
        _ => raise ParseErr(self.peek().pos, "expected 'as' in foreach")
      }
      let vname = match self.adv().kind {
        TVar(v) => v
        _ => raise ParseErr(self.peek().pos, "expected $var in foreach")
      }
      match self.adv().kind {
        TLParen => ()
        _ => raise ParseErr(self.peek().pos, "expected '(' in foreach")
      }
      let init_e = self.parse_pipe()
      match self.adv().kind {
        TSemi => ()
        _ => raise ParseErr(self.peek().pos, "expected ';' in foreach")
      }
      let upd_e = self.parse_pipe()
      let ext_e : JqFilter? = match self.peek().kind {
        TSemi => {
          let _ = self.adv()
          Some(self.parse_pipe())
        }
        _ => None
      }
      match self.adv().kind {
        TRParen => ()
        _ => raise ParseErr(self.peek().pos, "expected ')' in foreach")
      }
      FForeach(gen, vname, init_e, upd_e, ext_e)
    }
    TIdent(name) => {
      let args : Array[JqFilter] = []
      match self.peek().kind {
        TLParen => {
          let _ = self.adv()
          match self.peek().kind {
            TRParen => {
              let _ = self.adv()
            }
            _ =>
              while true {
                args.push(self.parse_pipe())
                match self.peek().kind {
                  TSemi => {
                    let _ = self.adv()
                  }
                  TRParen => {
                    let _ = self.adv()
                    break
                  }
                  _ => raise ParseErr(self.peek().pos, "expected ';' or ')' in call args")
                }
              }
          }
        }
        _ => ()
      }
      FCall(name, args)
    }
    _ => raise ParseErr(t.pos, "unexpected token in jq primary")
  }
}
