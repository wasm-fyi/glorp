///|
struct Parser {
  tokens : Array[TokenKind]
  mut pos : Int
}

///|
fn Parser::peek(self : Parser) -> TokenKind {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    Eof
  }
}

///|
fn Parser::advance(self : Parser) -> TokenKind {
  let tok = self.peek()
  if self.pos < self.tokens.length() {
    self.pos += 1
  }
  tok
}

///|
fn Parser::expect_name(self : Parser) -> String? {
  match self.peek() {
    Name(n) => {
      ignore(self.advance())
      Some(n)
    }
    _ => None
  }
}

///|
fn Parser::consume_punct(self : Parser, expected : TokenKind) -> Bool {
  match (self.peek(), expected) {
    (Bang, Bang) => { ignore(self.advance()); true }
    (Dollar, Dollar) => { ignore(self.advance()); true }
    (LParen, LParen) => { ignore(self.advance()); true }
    (RParen, RParen) => { ignore(self.advance()); true }
    (Spread, Spread) => { ignore(self.advance()); true }
    (Colon, Colon) => { ignore(self.advance()); true }
    (Eq, Eq) => { ignore(self.advance()); true }
    (At, At) => { ignore(self.advance()); true }
    (LBracket, LBracket) => { ignore(self.advance()); true }
    (RBracket, RBracket) => { ignore(self.advance()); true }
    (LBrace, LBrace) => { ignore(self.advance()); true }
    (RBrace, RBrace) => { ignore(self.advance()); true }
    _ => false
  }
}

///|
fn Parser::parse_type_name(self : Parser) -> String? {
  let mut res = ""
  if self.consume_punct(LBracket) {
    match self.parse_type_name() {
      Some(inner) => {
        if !self.consume_punct(RBracket) {
          return None
        }
        res = "[" + inner + "]"
      }
      None => return None
    }
  } else {
    match self.expect_name() {
      Some(n) => res = n
      None => return None
    }
  }
  if self.consume_punct(Bang) {
    res = res + "!"
  }
  Some(res)
}

///|
fn Parser::parse_value(self : Parser) -> GqlValue? {
  match self.peek() {
    Dollar => {
      ignore(self.advance())
      match self.expect_name() {
        Some(v) => Some(Var(v))
        None => None
      }
    }
    IntLit(v) => { ignore(self.advance()); Some(IntVal(v)) }
    FloatLit(s) => { ignore(self.advance()); Some(FloatVal(s)) }
    StringLit(s) => { ignore(self.advance()); Some(StringVal(s)) }
    Name(n) => {
      ignore(self.advance())
      if n == "true" { Some(BoolVal(true)) }
      else if n == "false" { Some(BoolVal(false)) }
      else if n == "null" { Some(NullVal) }
      else { Some(EnumVal(n)) }
    }
    LBracket => {
      ignore(self.advance())
      let items : Array[GqlValue] = []
      while true {
        match self.peek() {
          RBracket => { ignore(self.advance()); return Some(ListVal(items)) }
          Eof => return None
          _ => {
            match self.parse_value() {
              Some(v) => items.push(v)
              None => return None
            }
          }
        }
      }
      None
    }
    LBrace => {
      ignore(self.advance())
      let kvs : Array[(String, GqlValue)] = []
      while true {
        match self.peek() {
          RBrace => { ignore(self.advance()); return Some(ObjectVal(kvs)) }
          Eof => return None
          _ => {
            match self.expect_name() {
              Some(k) => {
                if !self.consume_punct(Colon) { return None }
                match self.parse_value() {
                  Some(v) => kvs.push((k, v))
                  None => return None
                }
              }
              None => return None
            }
          }
        }
      }
      None
    }
    _ => None
  }
}

///|
fn Parser::parse_arguments(self : Parser) -> Array[Argument]? {
  let args : Array[Argument] = []
  if !self.consume_punct(LParen) {
    return Some(args)
  }
  while true {
    match self.peek() {
      RParen => { ignore(self.advance()); return Some(args) }
      Eof => return None
      _ => {
        match self.expect_name() {
          Some(name) => {
            if !self.consume_punct(Colon) { return None }
            match self.parse_value() {
              Some(val) => args.push({ name, value: val })
              None => return None
            }
          }
          None => return None
        }
      }
    }
  }
  None
}

///|
fn Parser::parse_directives(self : Parser) -> Array[Directive]? {
  let dirs : Array[Directive] = []
  while self.consume_punct(At) {
    match self.expect_name() {
      Some(name) => {
        match self.parse_arguments() {
          Some(args) => dirs.push({ name, args })
          None => return None
        }
      }
      None => return None
    }
  }
  Some(dirs)
}

///|
fn Parser::parse_selection_set(self : Parser) -> Array[Selection]? {
  if !self.consume_punct(LBrace) {
    return None
  }
  let sels : Array[Selection] = []
  while true {
    match self.peek() {
      RBrace => {
        ignore(self.advance())
        if sels.length() == 0 {
          return None
        }
        return Some(sels)
      }
      Eof => return None
      Spread => {
        ignore(self.advance())
        match self.peek() {
          Name(n) => {
            if n == "on" {
              ignore(self.advance())
              match self.expect_name() {
                Some(tc) => {
                  match (self.parse_directives(), self.parse_selection_set()) {
                    (Some(dirs), Some(sub)) =>
                      sels.push(InlineFragmentSel({ type_cond: Some(tc), directives: dirs, selections: sub }))
                    _ => return None
                  }
                }
                None => return None
              }
            } else {
              ignore(self.advance())
              match self.parse_directives() {
                Some(dirs) => sels.push(FragmentSpreadSel({ name: n, directives: dirs }))
                None => return None
              }
            }
          }
          At | LBrace => {
            match (self.parse_directives(), self.parse_selection_set()) {
              (Some(dirs), Some(sub)) =>
                sels.push(InlineFragmentSel({ type_cond: None, directives: dirs, selections: sub }))
              _ => return None
            }
          }
          _ => return None
        }
      }
      Name(first_name) => {
        ignore(self.advance())
        let mut alias_name : String? = None
        let mut field_name = first_name
        if self.consume_punct(Colon) {
          alias_name = Some(first_name)
          match self.expect_name() {
            Some(fn2) => field_name = fn2
            None => return None
          }
        }
        let args = match self.parse_arguments() {
          Some(a) => a
          None => return None
        }
        let dirs = match self.parse_directives() {
          Some(d) => d
          None => return None
        }
        let sub = match self.peek() {
          LBrace => {
            match self.parse_selection_set() {
              Some(s) => s
              None => return None
            }
          }
          _ => []
        }
        sels.push(FieldSel({
          alias_name,
          name: field_name,
          args,
          directives: dirs,
          selections: sub,
        }))
      }
      _ => return None
    }
  }
  None
}

///|
fn Parser::parse_var_defs(self : Parser) -> Array[VariableDef]? {
  let vars : Array[VariableDef] = []
  if !self.consume_punct(LParen) {
    return Some(vars)
  }
  while true {
    match self.peek() {
      RParen => { ignore(self.advance()); return Some(vars) }
      Dollar => {
        ignore(self.advance())
        let name = match self.expect_name() {
          Some(n) => n
          None => return None
        }
        if !self.consume_punct(Colon) { return None }
        let tname = match self.parse_type_name() {
          Some(t) => t
          None => return None
        }
        let def_val = if self.consume_punct(Eq) {
          match self.parse_value() {
            Some(v) => Some(v)
            None => return None
          }
        } else {
          None
        }
        vars.push({ name, type_name: tname, default_val: def_val })
      }
      _ => return None
    }
  }
  None
}

///|
pub fn parse_document(src : String) -> Document? {
  let tokens = tokenize(src)
  for t in tokens {
    match t {
      LexError(_) => return None
      _ => ()
    }
  }
  let p : Parser = { tokens, pos: 0 }
  let defs : Array[Definition] = []

  while true {
    match p.peek() {
      Eof => return Some({ definitions: defs })
      LBrace => {
        // Shorthand query
        match p.parse_selection_set() {
          Some(sels) => defs.push(Op({ op_type: Query, name: None, vars: [], directives: [], selections: sels }))
          None => return None
        }
      }
      Name(kw) => {
        if kw == "fragment" {
          ignore(p.advance())
          let fname = match p.expect_name() {
            Some(n) => n
            None => return None
          }
          if fname == "on" { return None }
          match p.expect_name() {
            Some(on_kw) => if on_kw != "on" { return None }
            None => return None
          }
          let tcond = match p.expect_name() {
            Some(t) => t
            None => return None
          }
          let dirs = match p.parse_directives() {
            Some(d) => d
            None => return None
          }
          let sels = match p.parse_selection_set() {
            Some(s) => s
            None => return None
          }
          defs.push(Frag({ name: fname, type_cond: tcond, directives: dirs, selections: sels }))
        } else if kw == "query" || kw == "mutation" || kw == "subscription" {
          ignore(p.advance())
          let op_type = if kw == "mutation" { Mutation } else if kw == "subscription" { Subscription } else { Query }
          let op_name = match p.peek() {
            Name(_) => p.expect_name()
            _ => None
          }
          let vars = match p.parse_var_defs() {
            Some(v) => v
            None => return None
          }
          let dirs = match p.parse_directives() {
            Some(d) => d
            None => return None
          }
          let sels = match p.parse_selection_set() {
            Some(s) => s
            None => return None
          }
          defs.push(Op({ op_type, name: op_name, vars, directives: dirs, selections: sels }))
        } else {
          return None
        }
      }
      _ => return None
    }
  }
  None
}
