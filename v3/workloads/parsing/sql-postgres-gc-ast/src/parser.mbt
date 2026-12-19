priv struct Parser {
  tokens : Array[Token]
  mut pos : Int
}

fn Parser::new(tokens : Array[Token]) -> Parser {
  { tokens, pos: 0 }
}

fn Parser::cur(self : Parser) -> Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

fn Parser::peek_kind(self : Parser) -> TokenKind {
  self.cur().kind
}

fn Parser::peek_at(self : Parser, delta : Int) -> TokenKind {
  let i = self.pos + delta
  if i >= 0 && i < self.tokens.length() {
    self.tokens[i].kind
  } else {
    Eof
  }
}

fn Parser::advance(self : Parser) -> Token {
  let t = self.cur()
  if self.pos < self.tokens.length() - 1 {
    self.pos = self.pos + 1
  }
  t
}

fn Parser::expect_ident(self : Parser) -> String raise SqlParseError {
  let t = self.cur()
  match t.kind {
    Ident(s) => {
      let _ = self.advance()
      s
    }
    QuotedIdent(s) => {
      let _ = self.advance()
      s
    }
    // Allow non-reserved PostgreSQL keywords as identifiers in common positions
    Key => {
      let _ = self.advance()
      "key"
    }
    Row => {
      let _ = self.advance()
      "row"
    }
    Range => {
      let _ = self.advance()
      "range"
    }
    Rows => {
      let _ = self.advance()
      "rows"
    }
    First => {
      let _ = self.advance()
      "first"
    }
    Last => {
      let _ = self.advance()
      "last"
    }
    Values => {
      let _ = self.advance()
      "values"
    }
    Filter => {
      let _ = self.advance()
      "filter"
    }
    Partition => {
      let _ = self.advance()
      "partition"
    }
    Next => {
      let _ = self.advance()
      "next"
    }
    Locked => {
      let _ = self.advance()
      "locked"
    }
    Skip => {
      let _ = self.advance()
      "skip"
    }
    Share => {
      let _ = self.advance()
      "share"
    }
    Conflict => {
      let _ = self.advance()
      "conflict"
    }
    Include => {
      let _ = self.advance()
      "include"
    }
    Stored => {
      let _ = self.advance()
      "stored"
    }
    Always => {
      let _ = self.advance()
      "always"
    }
    Groups => {
      let _ = self.advance()
      "groups"
    }
    Current => {
      let _ = self.advance()
      "current"
    }
    Ordinality => {
      let _ = self.advance()
      "ordinality"
    }
    _ => raise UnexpectedToken(t.span.line, t.span.col, "expected identifier")
  }
}

fn Parser::expect_lparen(self : Parser) -> Unit raise SqlParseError {
  let t = self.cur()
  match t.kind {
    LParen => {
      let _ = self.advance()
    }
    _ => raise UnexpectedToken(t.span.line, t.span.col, "expected '('")
  }
}

fn Parser::expect_rparen(self : Parser) -> Unit raise SqlParseError {
  let t = self.cur()
  match t.kind {
    RParen => {
      let _ = self.advance()
    }
    _ => raise UnexpectedToken(t.span.line, t.span.col, "expected ')'")
  }
}

fn Parser::consume_if_comma(self : Parser) -> Bool {
  match self.peek_kind() {
    Comma => {
      let _ = self.advance()
      true
    }
    _ => false
  }
}

fn Parser::parse_type_name(self : Parser) -> String raise SqlParseError {
  let base = self.expect_ident()
  let buf = StringBuilder()
  buf.write_string(base)
  // Handle multi-word PostgreSQL types like "DOUBLE PRECISION" or "TIMESTAMP WITH TIME ZONE"
  match self.peek_kind() {
    Ident(nxt) => {
      let up = ascii_upper(nxt)
      if up == "PRECISION" || up == "VARYING" || up == "WITHOUT" {
        let _ = self.advance()
        buf.write_char(' ')
        buf.write_string(nxt)
      }
    }
    With => {
      let _ = self.advance()
      buf.write_string(" WITH")
      match self.peek_kind() {
        Ident(t1) => {
          let _ = self.advance()
          buf.write_char(' ')
          buf.write_string(t1)
          match self.peek_kind() {
            Ident(t2) => {
              let _ = self.advance()
              buf.write_char(' ')
              buf.write_string(t2)
            }
            _ => ()
          }
        }
        _ => ()
      }
    }
    _ => ()
  }
  // Optional type modifier: NUMERIC(12, 2), VARCHAR(255)
  match self.peek_kind() {
    LParen => {
      let _ = self.advance()
      buf.write_char('(')
      let mut first = true
      while true {
        match self.peek_kind() {
          RParen | Eof => break
          _ => {
            if !first {
              buf.write_string(", ")
            }
            first = false
            match self.advance().kind {
              IntLit(n) => buf.write_string(n.to_string())
              Ident(s) => buf.write_string(s)
              _ => buf.write_char('?')
            }
            let _ = self.consume_if_comma()
          }
        }
      }
      self.expect_rparen()
      buf.write_char(')')
    }
    _ => ()
  }
  // Optional array suffix []
  while true {
    match self.peek_kind() {
      LBracket => {
        let _ = self.advance()
        match self.peek_kind() {
          RBracket => {
            let _ = self.advance()
            buf.write_string("[]")
          }
          _ => {
            let t = self.cur()
            raise UnexpectedToken(t.span.line, t.span.col, "expected ']' in array type")
          }
        }
      }
      _ => break
    }
  }
  buf.to_string()
}

fn Parser::parse_opt_alias(self : Parser) -> String? raise SqlParseError {
  match self.peek_kind() {
    As => {
      let _ = self.advance()
      Some(self.expect_ident())
    }
    Ident(s) => {
      let _ = self.advance()
      Some(s)
    }
    QuotedIdent(s) => {
      let _ = self.advance()
      Some(s)
    }
    _ => None
  }
}

fn Parser::parse_expr_list(self : Parser) -> Array[Expr] raise SqlParseError {
  let out : Array[Expr] = []
  out.push(self.parse_expr(0))
  while self.consume_if_comma() {
    out.push(self.parse_expr(0))
  }
  out
}

fn Parser::parse_order_list(self : Parser) -> Array[OrderItem] raise SqlParseError {
  let out : Array[OrderItem] = []
  while true {
    let e = self.parse_expr(0)
    let mut desc = false
    match self.peek_kind() {
      Asc => {
        let _ = self.advance()
      }
      Desc => {
        let _ = self.advance()
        desc = true
      }
      _ => ()
    }
    let mut nulls_first : Bool? = None
    match self.peek_kind() {
      Nulls => {
        let _ = self.advance()
        match self.peek_kind() {
          First => {
            let _ = self.advance()
            nulls_first = Some(true)
          }
          Last => {
            let _ = self.advance()
            nulls_first = Some(false)
          }
          _ => {
            let t = self.cur()
            raise UnexpectedToken(t.span.line, t.span.col, "expected FIRST or LAST after NULLS")
          }
        }
      }
      _ => ()
    }
    out.push({ expr: e, desc, nulls_first })
    if !self.consume_if_comma() {
      break
    }
  }
  out
}

fn Parser::parse_frame_bound(self : Parser) -> FrameBound raise SqlParseError {
  let t = self.cur()
  match t.kind {
    Unbounded => {
      let _ = self.advance()
      match self.peek_kind() {
        Preceding => {
          let _ = self.advance()
          UnboundedPreceding
        }
        Following => {
          let _ = self.advance()
          UnboundedFollowing
        }
        _ => raise InvalidWindowFrame(t.span.line, t.span.col)
      }
    }
    Current => {
      let _ = self.advance()
      match self.peek_kind() {
        Row => {
          let _ = self.advance()
          CurrentRow
        }
        _ => raise InvalidWindowFrame(t.span.line, t.span.col)
      }
    }
    _ => {
      let off_expr = self.parse_expr(50)
      match self.peek_kind() {
        Preceding => {
          let _ = self.advance()
          Preceding(off_expr)
        }
        Following => {
          let _ = self.advance()
          Following(off_expr)
        }
        _ => raise InvalidWindowFrame(t.span.line, t.span.col)
      }
    }
  }
}

fn Parser::parse_window_spec(self : Parser, win_name : String?) -> WindowSpec raise SqlParseError {
  self.expect_lparen()
  let mut base_window : String? = None
  match self.peek_kind() {
    Ident(s) => {
      let _ = self.advance()
      base_window = Some(s)
    }
    _ => ()
  }
  let mut partition_by : Array[Expr] = []
  match self.peek_kind() {
    Partition => {
      let _ = self.advance()
      match self.peek_kind() {
        By => {
          let _ = self.advance()
          partition_by = self.parse_expr_list()
        }
        _ => {
          let t = self.cur()
          raise InvalidWindowFrame(t.span.line, t.span.col)
        }
      }
    }
    _ => ()
  }
  let mut order_by : Array[OrderItem] = []
  match self.peek_kind() {
    Order => {
      let _ = self.advance()
      match self.peek_kind() {
        By => {
          let _ = self.advance()
          order_by = self.parse_order_list()
        }
        _ => {
          let t = self.cur()
          raise InvalidWindowFrame(t.span.line, t.span.col)
        }
      }
    }
    _ => ()
  }
  let mut frame : WindowFrame? = None
  let maybe_units : FrameUnits? = match self.peek_kind() {
    Rows => {
      let _ = self.advance()
      Some(Rows)
    }
    Range => {
      let _ = self.advance()
      Some(Range)
    }
    Groups => {
      let _ = self.advance()
      Some(Groups)
    }
    _ => None
  }
  match maybe_units {
    Some(units) => {
      let (sb, eb) : (FrameBound, FrameBound?) = match self.peek_kind() {
        Between => {
          let _ = self.advance()
          let b1 = self.parse_frame_bound()
          match self.peek_kind() {
            And => {
              let _ = self.advance()
              let b2 = self.parse_frame_bound()
              (b1, Some(b2))
            }
            _ => {
              let t = self.cur()
              raise InvalidWindowFrame(t.span.line, t.span.col)
            }
          }
        }
        _ => (self.parse_frame_bound(), None)
      }
      let mut excl : FrameExclusion = NoOthers
      match self.peek_kind() {
        Exclude => {
          let _ = self.advance()
          match self.peek_kind() {
            Current => {
              let _ = self.advance()
              match self.peek_kind() {
                Row => {
                  let _ = self.advance()
                  excl = CurrentRow
                }
                _ => {
                  let t = self.cur()
                  raise InvalidWindowFrame(t.span.line, t.span.col)
                }
              }
            }
            Group => {
              let _ = self.advance()
              excl = Group
            }
            Ties => {
              let _ = self.advance()
              excl = Ties
            }
            No => {
              let _ = self.advance()
              match self.peek_kind() {
                Others => {
                  let _ = self.advance()
                  excl = NoOthers
                }
                _ => {
                  let t = self.cur()
                  raise InvalidWindowFrame(t.span.line, t.span.col)
                }
              }
            }
            _ => {
              let t = self.cur()
              raise InvalidWindowFrame(t.span.line, t.span.col)
            }
          }
        }
        _ => ()
      }
      frame = Some({ units, start_bound: sb, end_bound: eb, exclusion: excl })
    }
    None => ()
  }
  self.expect_rparen()
  { name: win_name, base_window, partition_by, order_by, frame }
}

fn infix_precedence(k : TokenKind) -> Int {
  match k {
    Or => 10
    And => 20
    Eq | Neq | Lt | Lte | Gt | Gte => 30
    Like | Ilike | Similar | In | Between | Is | Not => 30
    RegexMatch | RegexIMatch | RegexNotMatch => 30
    JsonContains | JsonContained | JsonExists | JsonExistsAny | JsonExistsAll => 32
    Concat => 40
    Plus | Minus => 50
    Star | Slash | Percent => 60
    Caret => 70
    Arrow | ArrowText | HashArrow | HashArrowText => 75
    TypeCast | LBracket => 85
    _ => -1
  }
}

fn Parser::parse_primary(self : Parser) -> Expr raise SqlParseError {
  let t = self.cur()
  match t.kind {
    IntLit(v) => {
      let _ = self.advance()
      IntLit(v)
    }
    FloatLit(s) => {
      let _ = self.advance()
      FloatLit(s)
    }
    StrLit(s) => {
      let _ = self.advance()
      StrLit(s)
    }
    True => {
      let _ = self.advance()
      BoolLit(true)
    }
    False => {
      let _ = self.advance()
      BoolLit(false)
    }
    Null => {
      let _ = self.advance()
      NullLit
    }
    Param(idx) => {
      let _ = self.advance()
      Param(idx)
    }
    Minus => {
      let _ = self.advance()
      Unary(Neg, self.parse_expr(80))
    }
    Plus => {
      let _ = self.advance()
      Unary(Pos, self.parse_expr(80))
    }
    Not => {
      let _ = self.advance()
      match self.peek_kind() {
        Exists => {
          let _ = self.advance()
          self.expect_lparen()
          let q = self.parse_select_core([], false)
          self.expect_rparen()
          Exists(q, true)
        }
        _ => Unary(LogicalNot, self.parse_expr(25))
      }
    }
    Exists => {
      let _ = self.advance()
      self.expect_lparen()
      let q = self.parse_select_core([], false)
      self.expect_rparen()
      Exists(q, false)
    }
    Cast => {
      let _ = self.advance()
      self.expect_lparen()
      let e = self.parse_expr(0)
      match self.peek_kind() {
        As => {
          let _ = self.advance()
        }
        _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected AS in CAST")
      }
      let ty = self.parse_type_name()
      self.expect_rparen()
      TypeCast(e, ty)
    }
    Extract => {
      let _ = self.advance()
      self.expect_lparen()
      let field = self.expect_ident()
      match self.peek_kind() {
        From => {
          let _ = self.advance()
        }
        _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected FROM in EXTRACT")
      }
      let e = self.parse_expr(0)
      self.expect_rparen()
      Extract(field, e)
    }
    Coalesce => {
      let _ = self.advance()
      self.expect_lparen()
      let args = self.parse_expr_list()
      self.expect_rparen()
      Coalesce(args)
    }
    ArrayKw => {
      let _ = self.advance()
      match self.peek_kind() {
        LBracket => {
          let _ = self.advance()
          let elems : Array[Expr] = []
          match self.peek_kind() {
            RBracket => {
              let _ = self.advance()
            }
            _ => {
              let list = self.parse_expr_list()
              let mut i = 0
              while i < list.length() {
                elems.push(list[i])
                i = i + 1
              }
              match self.peek_kind() {
                RBracket => {
                  let _ = self.advance()
                }
                _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected ']'")
              }
            }
          }
          ArrayLit(elems)
        }
        LParen => {
          let _ = self.advance()
          let q = self.parse_select_core([], false)
          self.expect_rparen()
          SubqueryExpr(q)
        }
        _ => raise ExpectedExpr(t.span.line, t.span.col)
      }
    }
    Case => {
      let _ = self.advance()
      let operand : Expr? = match self.peek_kind() {
        When => None
        _ => Some(self.parse_expr(0))
      }
      let branches : Array[(Expr, Expr)] = []
      while true {
        match self.peek_kind() {
          When => {
            let _ = self.advance()
            let cond = self.parse_expr(0)
            match self.peek_kind() {
              Then => {
                let _ = self.advance()
              }
              _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected THEN")
            }
            let val = self.parse_expr(0)
            branches.push((cond, val))
          }
          _ => break
        }
      }
      let else_br : Expr? = match self.peek_kind() {
        Else => {
          let _ = self.advance()
          Some(self.parse_expr(0))
        }
        _ => None
      }
      match self.peek_kind() {
        End => {
          let _ = self.advance()
        }
        _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected END for CASE")
      }
      CaseWhen(operand, branches, else_br)
    }
    LParen => {
      let _ = self.advance()
      match self.peek_kind() {
        Select | With => {
          let q = self.parse_select_maybe_with()
          self.expect_rparen()
          SubqueryExpr(q)
        }
        _ => {
          let first = self.parse_expr(0)
          if self.consume_if_comma() {
            let items : Array[Expr] = [first]
            items.push(self.parse_expr(0))
            while self.consume_if_comma() {
              items.push(self.parse_expr(0))
            }
            self.expect_rparen()
            RowExpr(items)
          } else {
            self.expect_rparen()
            first
          }
        }
      }
    }
    Ident(_) | QuotedIdent(_) | Left | Right | Values | Key | Row | First | Last => {
      let name = self.expect_ident()
      // Function call: name([DISTINCT] args) [FILTER (WHERE ...)] [OVER ...]
      match self.peek_kind() {
        LParen => {
          let _ = self.advance()
          let mut is_distinct = false
          let args : Array[Expr] = []
          match self.peek_kind() {
            RParen => {
              let _ = self.advance()
            }
            Star => {
              let _ = self.advance()
              args.push(Ident("*"))
              self.expect_rparen()
            }
            _ => {
              match self.peek_kind() {
                Distinct => {
                  let _ = self.advance()
                  is_distinct = true
                }
                _ => ()
              }
              let list = self.parse_expr_list()
              let mut i = 0
              while i < list.length() {
                args.push(list[i])
                i = i + 1
              }
              self.expect_rparen()
            }
          }
          let mut filter_where : Expr? = None
          match self.peek_kind() {
            Filter => {
              let _ = self.advance()
              self.expect_lparen()
              match self.peek_kind() {
                Where => {
                  let _ = self.advance()
                  filter_where = Some(self.parse_expr(0))
                }
                _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected WHERE in FILTER")
              }
              self.expect_rparen()
            }
            _ => ()
          }
          let mut over_ref : WindowRef? = None
          match self.peek_kind() {
            Over => {
              let _ = self.advance()
              match self.peek_kind() {
                LParen => over_ref = Some(Inline(self.parse_window_spec(None)))
                _ => over_ref = Some(Named(self.expect_ident()))
              }
            }
            _ => ()
          }
          FuncCall(name, args, is_distinct, filter_where, over_ref)
        }
        Dot => {
          let parts : Array[String] = [name]
          while true {
            match self.peek_kind() {
              Dot => {
                let _ = self.advance()
                match self.peek_kind() {
                  Star => {
                    let _ = self.advance()
                    parts.push("*")
                    break
                  }
                  _ => parts.push(self.expect_ident())
                }
              }
              _ => break
            }
          }
          CompoundIdent(parts)
        }
        _ => Ident(name)
      }
    }
    _ => raise ExpectedExpr(t.span.line, t.span.col)
  }
}

fn Parser::parse_expr(self : Parser, min_prec : Int) -> Expr raise SqlParseError {
  let mut lhs = self.parse_primary()
  while true {
    let k = self.peek_kind()
    let prec = infix_precedence(k)
    if prec < min_prec {
      break
    }
    match k {
      TypeCast => {
        let _ = self.advance()
        let ty = self.parse_type_name()
        lhs = TypeCast(lhs, ty)
      }
      LBracket => {
        let _ = self.advance()
        let idx = self.parse_expr(0)
        match self.peek_kind() {
          RBracket => {
            let _ = self.advance()
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected ']'")
        }
        lhs = ArrayIndex(lhs, idx)
      }
      Is => {
        let _ = self.advance()
        let mut neg = false
        match self.peek_kind() {
          Not => {
            let _ = self.advance()
            neg = true
          }
          _ => ()
        }
        match self.peek_kind() {
          Null => {
            let _ = self.advance()
            lhs = IsNull(lhs, neg)
          }
          True => {
            let _ = self.advance()
            lhs = Binary(if neg { Neq } else { Eq }, lhs, BoolLit(true))
          }
          False => {
            let _ = self.advance()
            lhs = Binary(if neg { Neq } else { Eq }, lhs, BoolLit(false))
          }
          Distinct => {
            let _ = self.advance()
            match self.peek_kind() {
              From => {
                let _ = self.advance()
                let rhs = self.parse_expr(prec + 1)
                lhs = Binary(if neg { Eq } else { Neq }, lhs, rhs)
              }
              _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected FROM after IS DISTINCT")
            }
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected NULL/TRUE/FALSE after IS")
        }
      }
      Not => {
        // NOT IN / NOT BETWEEN / NOT LIKE / NOT ILIKE / NOT SIMILAR TO
        match self.peek_at(1) {
          In => {
            let _ = self.advance()
            let _ = self.advance()
            lhs = self.parse_in_rhs(lhs, true)
          }
          Between => {
            let _ = self.advance()
            let _ = self.advance()
            lhs = self.parse_between_rhs(lhs, true)
          }
          Like => {
            let _ = self.advance()
            let _ = self.advance()
            lhs = Binary(NotLike, lhs, self.parse_expr(prec + 1))
          }
          Ilike => {
            let _ = self.advance()
            let _ = self.advance()
            lhs = Binary(NotILike, lhs, self.parse_expr(prec + 1))
          }
          _ => break
        }
      }
      In => {
        let _ = self.advance()
        lhs = self.parse_in_rhs(lhs, false)
      }
      Between => {
        let _ = self.advance()
        lhs = self.parse_between_rhs(lhs, false)
      }
      Similar => {
        let _ = self.advance()
        match self.peek_kind() {
          To => {
            let _ = self.advance()
            lhs = Binary(SimilarTo, lhs, self.parse_expr(prec + 1))
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected TO after SIMILAR")
        }
      }
      _ => {
        let op : BinaryOpKind = match k {
          Or => Or
          And => And
          Eq => Eq
          Neq => Neq
          Lt => Lt
          Lte => Lte
          Gt => Gt
          Gte => Gte
          Like => Like
          Ilike => ILike
          RegexMatch => RegexMatch
          RegexIMatch => RegexIMatch
          RegexNotMatch => RegexNotMatch
          JsonContains => JsonContains
          JsonContained => JsonContained
          JsonExists => JsonExists
          JsonExistsAny => JsonExistsAny
          JsonExistsAll => JsonExistsAll
          Concat => Concat
          Plus => Add
          Minus => Sub
          Star => Mul
          Slash => Div
          Percent => Mod
          Caret => Pow
          Arrow => JsonArrow
          ArrowText => JsonArrowText
          HashArrow => JsonHashArrow
          HashArrowText => JsonHashArrowText
          _ => break
        }
        let _ = self.advance()
        let rhs = self.parse_expr(prec + 1)
        lhs = Binary(op, lhs, rhs)
      }
    }
  }
  lhs
}

fn Parser::parse_in_rhs(self : Parser, lhs : Expr, negated : Bool) -> Expr raise SqlParseError {
  self.expect_lparen()
  match self.peek_kind() {
    Select | With => {
      let q = self.parse_select_maybe_with()
      self.expect_rparen()
      InSubquery(lhs, q, negated)
    }
    _ => {
      let list = self.parse_expr_list()
      self.expect_rparen()
      InList(lhs, list, negated)
    }
  }
}

fn Parser::parse_between_rhs(self : Parser, lhs : Expr, negated : Bool) -> Expr raise SqlParseError {
  let lo = self.parse_expr(31)
  match self.peek_kind() {
    And => {
      let _ = self.advance()
    }
    _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected AND in BETWEEN")
  }
  let hi = self.parse_expr(31)
  Between(lhs, lo, hi, negated)
}

fn Parser::parse_select_item(self : Parser) -> SelectItem raise SqlParseError {
  match self.peek_kind() {
    Star => {
      let _ = self.advance()
      Wildcard
    }
    _ => {
      let e = self.parse_expr(0)
      match e {
        CompoundIdent(parts) =>
          if parts.length() >= 2 && parts[parts.length() - 1] == "*" {
            return QualifiedWildcard(parts[0])
          }
        _ => ()
      }
      let alias_name = self.parse_opt_alias()
      ExprItem(e, alias_name)
    }
  }
}

fn Parser::parse_select_items(self : Parser) -> Array[SelectItem] raise SqlParseError {
  let items : Array[SelectItem] = []
  items.push(self.parse_select_item())
  while self.consume_if_comma() {
    items.push(self.parse_select_item())
  }
  items
}

fn Parser::parse_table_factor(self : Parser) -> TableRef raise SqlParseError {
  let mut is_lateral = false
  match self.peek_kind() {
    Lateral => {
      let _ = self.advance()
      is_lateral = true
    }
    _ => ()
  }
  match self.peek_kind() {
    LParen => {
      let _ = self.advance()
      let subq = self.parse_select_maybe_with()
      self.expect_rparen()
      let alias_name = self.parse_opt_alias()
      SubqueryTable(subq, alias_name, is_lateral)
    }
    _ => {
      let first = self.expect_ident()
      match self.peek_kind() {
        LParen => {
          let _ = self.advance()
          let args : Array[Expr] = match self.peek_kind() {
            RParen => {
              let _ = self.advance()
              []
            }
            _ => {
              let l = self.parse_expr_list()
              self.expect_rparen()
              l
            }
          }
          let mut with_ord = false
          match self.peek_kind() {
            With =>
              match self.peek_at(1) {
                Ordinality => {
                  let _ = self.advance()
                  let _ = self.advance()
                  with_ord = true
                }
                _ => ()
              }
            _ => ()
          }
          let alias_name = self.parse_opt_alias()
          // Optional column alias list AS t(col1, col2)
          match self.peek_kind() {
            LParen => {
              let _ = self.advance()
              let _ = self.expect_ident()
              while self.consume_if_comma() {
                let _ = self.expect_ident()
              }
              self.expect_rparen()
            }
            _ => ()
          }
          TableFunc(first, args, alias_name, is_lateral, with_ord)
        }
        Dot => {
          let _ = self.advance()
          let tbl = self.expect_ident()
          let alias_name = self.parse_opt_alias()
          BaseTable(Some(first), tbl, alias_name)
        }
        _ => {
          let alias_name = self.parse_opt_alias()
          BaseTable(None, first, alias_name)
        }
      }
    }
  }
}

fn Parser::parse_table_ref(self : Parser) -> TableRef raise SqlParseError {
  let mut left = self.parse_table_factor()
  while true {
    let jkind : JoinKind? = match self.peek_kind() {
      Join => {
        let _ = self.advance()
        Some(Inner)
      }
      Inner => {
        let _ = self.advance()
        match self.peek_kind() {
          Join => {
            let _ = self.advance()
            Some(Inner)
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected JOIN after INNER")
        }
      }
      Left => {
        let _ = self.advance()
        match self.peek_kind() {
          Outer => {
            let _ = self.advance()
          }
          _ => ()
        }
        match self.peek_kind() {
          Join => {
            let _ = self.advance()
            Some(Left)
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected JOIN after LEFT")
        }
      }
      Right => {
        let _ = self.advance()
        match self.peek_kind() {
          Outer => {
            let _ = self.advance()
          }
          _ => ()
        }
        match self.peek_kind() {
          Join => {
            let _ = self.advance()
            Some(Right)
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected JOIN after RIGHT")
        }
      }
      Full => {
        let _ = self.advance()
        match self.peek_kind() {
          Outer => {
            let _ = self.advance()
          }
          _ => ()
        }
        match self.peek_kind() {
          Join => {
            let _ = self.advance()
            Some(Full)
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected JOIN after FULL")
        }
      }
      Cross => {
        let _ = self.advance()
        match self.peek_kind() {
          Join => {
            let _ = self.advance()
            Some(Cross)
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected JOIN after CROSS")
        }
      }
      _ => None
    }
    match jkind {
      None => break
      Some(jk) => {
        let right = self.parse_table_factor()
        let mut on_cond : Expr? = None
        let using_cols : Array[String] = []
        match self.peek_kind() {
          On => {
            let _ = self.advance()
            on_cond = Some(self.parse_expr(0))
          }
          Using => {
            let _ = self.advance()
            self.expect_lparen()
            using_cols.push(self.expect_ident())
            while self.consume_if_comma() {
              using_cols.push(self.expect_ident())
            }
            self.expect_rparen()
          }
          _ => ()
        }
        left = JoinTable(jk, left, right, on_cond, using_cols)
      }
    }
  }
  left
}

fn Parser::parse_from_list(self : Parser) -> Array[TableRef] raise SqlParseError {
  let out : Array[TableRef] = []
  out.push(self.parse_table_ref())
  while self.consume_if_comma() {
    out.push(self.parse_table_ref())
  }
  out
}

fn Parser::parse_cte_list(self : Parser) -> (Array[CteItem], Bool) raise SqlParseError {
  let _ = self.advance() // consume WITH
  let mut recursive = false
  match self.peek_kind() {
    Recursive => {
      let _ = self.advance()
      recursive = true
    }
    _ => ()
  }
  let ctes : Array[CteItem] = []
  while true {
    let name = self.expect_ident()
    let cols : Array[String] = []
    match self.peek_kind() {
      LParen => {
        let _ = self.advance()
        cols.push(self.expect_ident())
        while self.consume_if_comma() {
          cols.push(self.expect_ident())
        }
        self.expect_rparen()
      }
      _ => ()
    }
    match self.peek_kind() {
      As => {
        let _ = self.advance()
      }
      _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected AS in CTE")
    }
    let mut mat : CteMaterialized = MatDefault
    match self.peek_kind() {
      Materialized => {
        let _ = self.advance()
        mat = Materialized
      }
      Not => {
        let _ = self.advance()
        match self.peek_kind() {
          Materialized => {
            let _ = self.advance()
            mat = NotMaterialized
          }
          _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected MATERIALIZED after NOT")
        }
      }
      _ => ()
    }
    self.expect_lparen()
    let query = self.parse_select_maybe_with()
    self.expect_rparen()
    ctes.push({ name, columns: cols, materialized: mat, query })
    if !self.consume_if_comma() {
      break
    }
  }
  (ctes, recursive)
}

fn Parser::parse_select_maybe_with(self : Parser) -> SelectStmt raise SqlParseError {
  match self.peek_kind() {
    With => {
      let (ctes, rec) = self.parse_cte_list()
      self.parse_select_core(ctes, rec)
    }
    _ => self.parse_select_core([], false)
  }
}

fn Parser::parse_select_core(
  self : Parser,
  ctes : Array[CteItem],
  recursive : Bool,
) -> SelectStmt raise SqlParseError {
  let t0 = self.cur()
  match t0.kind {
    Select => {
      let _ = self.advance()
    }
    _ => raise InvalidClause(t0.span.line, t0.span.col, "expected SELECT")
  }
  let mut distinct = false
  let mut distinct_on : Array[Expr] = []
  match self.peek_kind() {
    Distinct => {
      let _ = self.advance()
      distinct = true
      match self.peek_kind() {
        On => {
          let _ = self.advance()
          self.expect_lparen()
          distinct_on = self.parse_expr_list()
          self.expect_rparen()
        }
        _ => ()
      }
    }
    All => {
      let _ = self.advance()
    }
    _ => ()
  }
  let projection = self.parse_select_items()
  let from_list : Array[TableRef] = match self.peek_kind() {
    From => {
      let _ = self.advance()
      self.parse_from_list()
    }
    _ => []
  }
  let where_clause : Expr? = match self.peek_kind() {
    Where => {
      let _ = self.advance()
      Some(self.parse_expr(0))
    }
    _ => None
  }
  let group_by : Array[Expr] = match self.peek_kind() {
    Group => {
      let _ = self.advance()
      match self.peek_kind() {
        By => {
          let _ = self.advance()
          self.parse_expr_list()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected BY after GROUP")
      }
    }
    _ => []
  }
  let having : Expr? = match self.peek_kind() {
    Having => {
      let _ = self.advance()
      Some(self.parse_expr(0))
    }
    _ => None
  }
  let windows : Array[WindowSpec] = []
  match self.peek_kind() {
    Window => {
      let _ = self.advance()
      while true {
        let wname = self.expect_ident()
        match self.peek_kind() {
          As => {
            let _ = self.advance()
          }
          _ => raise InvalidWindowFrame(self.cur().span.line, self.cur().span.col)
        }
        windows.push(self.parse_window_spec(Some(wname)))
        if !self.consume_if_comma() {
          break
        }
      }
    }
    _ => ()
  }
  let set_op : SetOpTail? = match self.peek_kind() {
    Union => {
      let _ = self.advance()
      let mut all = false
      match self.peek_kind() {
        All => {
          let _ = self.advance()
          all = true
        }
        Distinct => {
          let _ = self.advance()
        }
        _ => ()
      }
      Some({ op: Union, all, right: self.parse_select_core([], false) })
    }
    Intersect => {
      let _ = self.advance()
      let mut all = false
      match self.peek_kind() {
        All => {
          let _ = self.advance()
          all = true
        }
        _ => ()
      }
      Some({ op: Intersect, all, right: self.parse_select_core([], false) })
    }
    Except => {
      let _ = self.advance()
      let mut all = false
      match self.peek_kind() {
        All => {
          let _ = self.advance()
          all = true
        }
        _ => ()
      }
      Some({ op: Except, all, right: self.parse_select_core([], false) })
    }
    _ => None
  }
  let order_by : Array[OrderItem] = match self.peek_kind() {
    Order => {
      let _ = self.advance()
      match self.peek_kind() {
        By => {
          let _ = self.advance()
          self.parse_order_list()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected BY after ORDER")
      }
    }
    _ => []
  }
  let mut limit : Expr? = None
  let mut offset : Expr? = None
  match self.peek_kind() {
    Limit => {
      let _ = self.advance()
      limit = Some(self.parse_expr(0))
    }
    _ => ()
  }
  match self.peek_kind() {
    Offset => {
      let _ = self.advance()
      offset = Some(self.parse_expr(0))
      match self.peek_kind() {
        Row | Rows => {
          let _ = self.advance()
        }
        _ => ()
      }
    }
    _ => ()
  }
  match self.peek_kind() {
    Fetch => {
      let _ = self.advance()
      match self.peek_kind() {
        First | Next => {
          let _ = self.advance()
        }
        _ => ()
      }
      limit = Some(self.parse_expr(0))
      match self.peek_kind() {
        Row | Rows => {
          let _ = self.advance()
        }
        _ => ()
      }
      match self.peek_kind() {
        Only => {
          let _ = self.advance()
        }
        _ => ()
      }
    }
    _ => ()
  }
  let mut locking : LockingClause? = None
  match self.peek_kind() {
    For => {
      let _ = self.advance()
      let mut for_upd = false
      match self.peek_kind() {
        Update => {
          let _ = self.advance()
          for_upd = true
        }
        Share => {
          let _ = self.advance()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected UPDATE or SHARE after FOR")
      }
      let mut skip_l = false
      match self.peek_kind() {
        Skip => {
          let _ = self.advance()
          match self.peek_kind() {
            Locked => {
              let _ = self.advance()
              skip_l = true
            }
            _ => ()
          }
        }
        _ => ()
      }
      locking = Some({ for_update: for_upd, skip_locked: skip_l })
    }
    _ => ()
  }
  {
    ctes,
    recursive,
    distinct,
    distinct_on,
    projection,
    from_list,
    where_clause,
    group_by,
    having,
    windows,
    set_op,
    order_by,
    limit,
    offset,
    locking,
  }
}

fn Parser::parse_returning(self : Parser) -> Array[SelectItem] raise SqlParseError {
  match self.peek_kind() {
    Returning => {
      let _ = self.advance()
      self.parse_select_items()
    }
    _ => []
  }
}

fn Parser::parse_insert(
  self : Parser,
  ctes : Array[CteItem],
  recursive : Bool,
) -> InsertStmt raise SqlParseError {
  let _ = self.advance() // INSERT
  match self.peek_kind() {
    Into => {
      let _ = self.advance()
    }
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected INTO after INSERT")
  }
  let table_name = self.expect_ident()
  let columns : Array[String] = []
  match self.peek_kind() {
    LParen => {
      let _ = self.advance()
      columns.push(self.expect_ident())
      while self.consume_if_comma() {
        columns.push(self.expect_ident())
      }
      self.expect_rparen()
    }
    _ => ()
  }
  let source : InsertSource = match self.peek_kind() {
    Values => {
      let _ = self.advance()
      let rows : Array[Array[Expr]] = []
      while true {
        self.expect_lparen()
        rows.push(self.parse_expr_list())
        self.expect_rparen()
        if !self.consume_if_comma() {
          break
        }
      }
      ValuesRows(rows)
    }
    Select | With => QuerySource(self.parse_select_maybe_with())
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected VALUES or SELECT in INSERT")
  }
  let conflict_cols : Array[String] = []
  let mut conflict_action : ConflictAction? = None
  match self.peek_kind() {
    On => {
      let _ = self.advance()
      match self.peek_kind() {
        Conflict => {
          let _ = self.advance()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected CONFLICT after ON")
      }
      match self.peek_kind() {
        LParen => {
          let _ = self.advance()
          conflict_cols.push(self.expect_ident())
          while self.consume_if_comma() {
            conflict_cols.push(self.expect_ident())
          }
          self.expect_rparen()
        }
        _ => ()
      }
      match self.peek_kind() {
        Do => {
          let _ = self.advance()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected DO in ON CONFLICT")
      }
      match self.peek_kind() {
        Nothing => {
          let _ = self.advance()
          conflict_action = Some(DoNothing)
        }
        Update => {
          let _ = self.advance()
          match self.peek_kind() {
            Set => {
              let _ = self.advance()
            }
            _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected SET in DO UPDATE")
          }
          let assigns : Array[(String, Expr)] = []
          while true {
            let col = self.expect_ident()
            match self.peek_kind() {
              Eq => {
                let _ = self.advance()
              }
              _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected '='")
            }
            let val = self.parse_expr(0)
            assigns.push((col, val))
            if !self.consume_if_comma() {
              break
            }
          }
          let wh : Expr? = match self.peek_kind() {
            Where => {
              let _ = self.advance()
              Some(self.parse_expr(0))
            }
            _ => None
          }
          conflict_action = Some(DoUpdate(assigns, wh))
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected NOTHING or UPDATE after DO")
      }
    }
    _ => ()
  }
  let returning = self.parse_returning()
  { ctes, recursive, table_name, columns, source, conflict_cols, conflict_action, returning }
}

fn Parser::parse_update(
  self : Parser,
  ctes : Array[CteItem],
  recursive : Bool,
) -> UpdateStmt raise SqlParseError {
  let _ = self.advance() // UPDATE
  let table_name = self.expect_ident()
  let alias_name = self.parse_opt_alias()
  match self.peek_kind() {
    Set => {
      let _ = self.advance()
    }
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected SET in UPDATE")
  }
  let assignments : Array[(String, Expr)] = []
  while true {
    let col = self.expect_ident()
    match self.peek_kind() {
      Eq => {
        let _ = self.advance()
      }
      _ => raise UnexpectedToken(self.cur().span.line, self.cur().span.col, "expected '=' in SET")
    }
    assignments.push((col, self.parse_expr(0)))
    if !self.consume_if_comma() {
      break
    }
  }
  let from_list : Array[TableRef] = match self.peek_kind() {
    From => {
      let _ = self.advance()
      self.parse_from_list()
    }
    _ => []
  }
  let where_clause : Expr? = match self.peek_kind() {
    Where => {
      let _ = self.advance()
      Some(self.parse_expr(0))
    }
    _ => None
  }
  let returning = self.parse_returning()
  { ctes, recursive, table_name, alias_name, assignments, from_list, where_clause, returning }
}

fn Parser::parse_delete(
  self : Parser,
  ctes : Array[CteItem],
  recursive : Bool,
) -> DeleteStmt raise SqlParseError {
  let _ = self.advance() // DELETE
  match self.peek_kind() {
    From => {
      let _ = self.advance()
    }
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected FROM after DELETE")
  }
  let table_name = self.expect_ident()
  let alias_name = self.parse_opt_alias()
  let using_list : Array[TableRef] = match self.peek_kind() {
    Using => {
      let _ = self.advance()
      self.parse_from_list()
    }
    _ => []
  }
  let where_clause : Expr? = match self.peek_kind() {
    Where => {
      let _ = self.advance()
      Some(self.parse_expr(0))
    }
    _ => None
  }
  let returning = self.parse_returning()
  { ctes, recursive, table_name, alias_name, using_list, where_clause, returning }
}

fn Parser::parse_col_constraint(self : Parser) -> ColConstraint? raise SqlParseError {
  match self.peek_kind() {
    Not => {
      let _ = self.advance()
      match self.peek_kind() {
        Null => {
          let _ = self.advance()
          Some(NotNull)
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected NULL after NOT")
      }
    }
    Primary => {
      let _ = self.advance()
      match self.peek_kind() {
        Key => {
          let _ = self.advance()
          Some(PrimaryKey)
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected KEY after PRIMARY")
      }
    }
    Unique => {
      let _ = self.advance()
      Some(Unique)
    }
    Default => {
      let _ = self.advance()
      Some(DefaultVal(self.parse_expr(0)))
    }
    Check => {
      let _ = self.advance()
      self.expect_lparen()
      let e = self.parse_expr(0)
      self.expect_rparen()
      Some(CheckExpr(e))
    }
    References => {
      let _ = self.advance()
      let ref_tbl = self.expect_ident()
      let mut ref_col : String? = None
      match self.peek_kind() {
        LParen => {
          let _ = self.advance()
          ref_col = Some(self.expect_ident())
          self.expect_rparen()
        }
        _ => ()
      }
      Some(References(ref_tbl, ref_col))
    }
    Generated => {
      let _ = self.advance()
      match self.peek_kind() {
        Always => {
          let _ = self.advance()
        }
        _ => ()
      }
      match self.peek_kind() {
        As => {
          let _ = self.advance()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected AS in GENERATED ALWAYS")
      }
      self.expect_lparen()
      let e = self.parse_expr(0)
      self.expect_rparen()
      match self.peek_kind() {
        Stored => {
          let _ = self.advance()
        }
        _ => ()
      }
      Some(GeneratedAlways(e))
    }
    _ => None
  }
}

fn Parser::parse_column_def(self : Parser) -> ColumnDef raise SqlParseError {
  let name = self.expect_ident()
  let type_name = self.parse_type_name()
  let constraints : Array[ColConstraint] = []
  while true {
    match self.parse_col_constraint() {
      Some(c) => constraints.push(c)
      None => break
    }
  }
  { name, type_name, constraints }
}

fn Parser::parse_create(self : Parser) -> Statement raise SqlParseError {
  let _ = self.advance() // CREATE
  let mut is_temp = false
  let mut is_unique = false
  match self.peek_kind() {
    Temp => {
      let _ = self.advance()
      is_temp = true
    }
    Unique => {
      let _ = self.advance()
      is_unique = true
    }
    _ => ()
  }
  match self.peek_kind() {
    Table => {
      let _ = self.advance()
      let mut if_not_exists = false
      match self.peek_kind() {
        If => {
          let _ = self.advance()
          match self.peek_kind() {
            Not => {
              let _ = self.advance()
              match self.peek_kind() {
                Exists => {
                  let _ = self.advance()
                  if_not_exists = true
                }
                _ => ()
              }
            }
            _ => ()
          }
        }
        _ => ()
      }
      let name = self.expect_ident()
      self.expect_lparen()
      let columns : Array[ColumnDef] = []
      let table_constraints : Array[(String?, ColConstraint)] = []
      while true {
        match self.peek_kind() {
          RParen | Eof => break
          Constraint => {
            let _ = self.advance()
            let cname = self.expect_ident()
            match self.parse_col_constraint() {
              Some(c) => {
                // Skip optional column list for table-level PRIMARY KEY / UNIQUE (...)
                match self.peek_kind() {
                  LParen => {
                    let _ = self.advance()
                    let _ = self.expect_ident()
                    while self.consume_if_comma() {
                      let _ = self.expect_ident()
                    }
                    self.expect_rparen()
                  }
                  _ => ()
                }
                table_constraints.push((Some(cname), c))
              }
              None => raise InvalidClause(self.cur().span.line, self.cur().span.col, "invalid table constraint")
            }
          }
          Primary | Unique | Check =>
            match self.parse_col_constraint() {
              Some(c) => {
                match self.peek_kind() {
                  LParen => {
                    let _ = self.advance()
                    let _ = self.expect_ident()
                    while self.consume_if_comma() {
                      let _ = self.expect_ident()
                    }
                    self.expect_rparen()
                  }
                  _ => ()
                }
                table_constraints.push((None, c))
              }
              None => ()
            }
          _ => columns.push(self.parse_column_def())
        }
        if !self.consume_if_comma() {
          break
        }
      }
      self.expect_rparen()
      let mut partition_by : (String, Array[Expr])? = None
      match self.peek_kind() {
        Partition => {
          let _ = self.advance()
          match self.peek_kind() {
            By => {
              let _ = self.advance()
              let strat = self.expect_ident()
              self.expect_lparen()
              let keys = self.parse_expr_list()
              self.expect_rparen()
              partition_by = Some((strat, keys))
            }
            _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected BY after PARTITION")
          }
        }
        _ => ()
      }
      CreateTable({
        temp: is_temp,
        if_not_exists,
        name,
        columns,
        table_constraints,
        partition_by,
      })
    }
    Index => {
      let _ = self.advance()
      let mut concurrently = false
      match self.peek_kind() {
        Concurrently => {
          let _ = self.advance()
          concurrently = true
        }
        _ => ()
      }
      let mut if_not_exists = false
      match self.peek_kind() {
        If => {
          let _ = self.advance()
          match self.peek_kind() {
            Not => {
              let _ = self.advance()
              match self.peek_kind() {
                Exists => {
                  let _ = self.advance()
                  if_not_exists = true
                }
                _ => ()
              }
            }
            _ => ()
          }
        }
        _ => ()
      }
      let name = self.expect_ident()
      match self.peek_kind() {
        On => {
          let _ = self.advance()
        }
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected ON in CREATE INDEX")
      }
      let table_name = self.expect_ident()
      let mut method_name = "btree"
      match self.peek_kind() {
        Using => {
          let _ = self.advance()
          method_name = self.expect_ident()
        }
        _ => ()
      }
      self.expect_lparen()
      let exprs = self.parse_expr_list()
      self.expect_rparen()
      let include_cols : Array[String] = []
      match self.peek_kind() {
        Include => {
          let _ = self.advance()
          self.expect_lparen()
          include_cols.push(self.expect_ident())
          while self.consume_if_comma() {
            include_cols.push(self.expect_ident())
          }
          self.expect_rparen()
        }
        _ => ()
      }
      let where_clause : Expr? = match self.peek_kind() {
        Where => {
          let _ = self.advance()
          Some(self.parse_expr(0))
        }
        _ => None
      }
      CreateIndex({
        unique: is_unique,
        concurrently,
        if_not_exists,
        name,
        table_name,
        method_name,
        exprs,
        include_cols,
        where_clause,
      })
    }
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected TABLE or INDEX after CREATE")
  }
}

fn Parser::parse_alter(self : Parser) -> AlterTableStmt raise SqlParseError {
  let _ = self.advance() // ALTER
  match self.peek_kind() {
    Table => {
      let _ = self.advance()
    }
    _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected TABLE after ALTER")
  }
  let table_name = self.expect_ident()
  let actions : Array[AlterAction] = []
  while true {
    match self.peek_kind() {
      Add => {
        let _ = self.advance()
        match self.peek_kind() {
          Column => {
            let _ = self.advance()
            actions.push(AddColumn(self.parse_column_def()))
          }
          Constraint => {
            let _ = self.advance()
            let cname = self.expect_ident()
            match self.parse_col_constraint() {
              Some(c) => actions.push(AddTableConstraint(cname, c))
              None => raise InvalidClause(self.cur().span.line, self.cur().span.col, "invalid constraint in ALTER")
            }
          }
          _ => actions.push(AddColumn(self.parse_column_def()))
        }
      }
      Drop => {
        let _ = self.advance()
        match self.peek_kind() {
          Column => {
            let _ = self.advance()
          }
          _ => ()
        }
        actions.push(DropColumn(self.expect_ident()))
      }
      Alter => {
        let _ = self.advance()
        match self.peek_kind() {
          Column => {
            let _ = self.advance()
          }
          _ => ()
        }
        let col = self.expect_ident()
        match self.peek_kind() {
          Set => {
            let _ = self.advance()
            match self.peek_kind() {
              Default => {
                let _ = self.advance()
                actions.push(SetColDefault(col, self.parse_expr(0)))
              }
              _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected DEFAULT after SET")
            }
          }
          _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected SET in ALTER COLUMN")
        }
      }
      Rename => {
        let _ = self.advance()
        match self.peek_kind() {
          Column => {
            let _ = self.advance()
          }
          _ => ()
        }
        let old_col = self.expect_ident()
        match self.peek_kind() {
          To => {
            let _ = self.advance()
          }
          _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected TO in RENAME COLUMN")
        }
        actions.push(RenameColumn(old_col, self.expect_ident()))
      }
      _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "unknown ALTER TABLE action")
    }
    if !self.consume_if_comma() {
      break
    }
  }
  { table_name, actions }
}

fn Parser::parse_statement(self : Parser) -> Statement raise SqlParseError {
  match self.peek_kind() {
    With => {
      let (ctes, rec) = self.parse_cte_list()
      match self.peek_kind() {
        Select => Select(self.parse_select_core(ctes, rec))
        Insert => Insert(self.parse_insert(ctes, rec))
        Update => Update(self.parse_update(ctes, rec))
        Delete => Delete(self.parse_delete(ctes, rec))
        _ => raise InvalidClause(self.cur().span.line, self.cur().span.col, "expected SELECT/INSERT/UPDATE/DELETE after WITH")
      }
    }
    Select => Select(self.parse_select_core([], false))
    Insert => Insert(self.parse_insert([], false))
    Update => Update(self.parse_update([], false))
    Delete => Delete(self.parse_delete([], false))
    Create => self.parse_create()
    Alter => AlterTable(self.parse_alter())
    _ => {
      let t = self.cur()
      raise UnexpectedToken(t.span.line, t.span.col, "unexpected statement start")
    }
  }
}

fn Parser::synchronize(self : Parser) -> Unit {
  while true {
    match self.peek_kind() {
      Eof => break
      Semicolon => {
        let _ = self.advance()
        break
      }
      _ => {
        let _ = self.advance()
      }
    }
  }
}

pub fn parse_script(src : String) -> (Array[ParseOutcome], Int) {
  let (tokens, lex_errs) = tokenize_all(src)
  let p = Parser::new(tokens)
  let outcomes : Array[ParseOutcome] = []
  let mut i = 0
  while i < lex_errs.length() {
    let (l, c, msg) = lex_errs[i]
    outcomes.push(Recovered(l, c, 1, msg))
    i = i + 1
  }
  while true {
    while true {
      match p.peek_kind() {
        Semicolon => {
          let _ = p.advance()
        }
        _ => break
      }
    }
    match p.peek_kind() {
      Eof => break
      _ => ()
    }
    try {
      let stmt = p.parse_statement()
      // Expect statement terminator ';' or EOF
      match p.peek_kind() {
        Semicolon => {
          let _ = p.advance()
        }
        Eof => ()
        _ => {
          let t = p.cur()
          raise UnexpectedToken(t.span.line, t.span.col, "trailing tokens after statement")
        }
      }
      outcomes.push(Parsed(stmt))
    } catch {
      LexError(l, c, msg) => {
        outcomes.push(Recovered(l, c, 1, msg))
        p.synchronize()
      }
      UnexpectedToken(l, c, msg) => {
        outcomes.push(Recovered(l, c, 2, msg))
        p.synchronize()
      }
      ExpectedExpr(l, c) => {
        outcomes.push(Recovered(l, c, 3, "expected expression"))
        p.synchronize()
      }
      InvalidWindowFrame(l, c) => {
        outcomes.push(Recovered(l, c, 4, "invalid window frame"))
        p.synchronize()
      }
      InvalidClause(l, c, msg) => {
        outcomes.push(Recovered(l, c, 5, msg))
        p.synchronize()
      }
    }
  }
  (outcomes, tokens.length())
}
