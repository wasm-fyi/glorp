// GraphQL Lexer & Recursive-Descent Parser

pub suberror GqlParseError {
  SyntaxError(String)
}

priv struct GqlParser {
  src : String
  len : Int
  mut pos : Int
}

fn GqlParser::new(src : String) -> GqlParser {
  { src, len: src.length(), pos: 0 }
}

fn GqlParser::eof(self : GqlParser) -> Bool {
  self.pos >= self.len
}

fn GqlParser::peek(self : GqlParser) -> Char {
  if self.pos >= self.len {
    '\u0000'
  } else {
    Int::unsafe_to_char(self.src[self.pos].to_int())
  }
}

fn GqlParser::peek_at(self : GqlParser, off : Int) -> Char {
  let idx = self.pos + off
  if idx < 0 || idx >= self.len {
    '\u0000'
  } else {
    Int::unsafe_to_char(self.src[idx].to_int())
  }
}

fn GqlParser::advance(self : GqlParser) -> Char {
  let c = self.peek()
  self.pos = self.pos + 1
  c
}

fn is_name_start(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

fn is_name_cont(c : Char) -> Bool {
  is_name_start(c) || (c >= '0' && c <= '9')
}

fn GqlParser::skip_ignored(self : GqlParser) -> Unit {
  while !self.eof() {
    let c = self.peek()
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ',' {
      self.pos = self.pos + 1
    } else if c == '#' {
      while !self.eof() && self.peek() != '\n' {
        self.pos = self.pos + 1
      }
    } else {
      break
    }
  }
}

fn GqlParser::expect(self : GqlParser, ch : Char) -> Unit raise GqlParseError {
  self.skip_ignored()
  if self.peek() != ch {
    raise SyntaxError("expected char")
  }
  ignore(self.advance())
}

fn GqlParser::parse_name(self : GqlParser) -> String raise GqlParseError {
  self.skip_ignored()
  if self.eof() || !is_name_start(self.peek()) {
    raise SyntaxError("expected GraphQL Name")
  }
  let sb = StringBuilder()
  while !self.eof() && is_name_cont(self.peek()) {
    sb.write_char(self.advance())
  }
  sb.to_string()
}

fn GqlParser::parse_string_lit(self : GqlParser) -> String raise GqlParseError {
  ignore(self.advance()) // '"'
  let sb = StringBuilder()
  while !self.eof() && self.peek() != '"' {
    let c = self.advance()
    if c == '\\' && !self.eof() {
      sb.write_char(self.advance())
    } else {
      sb.write_char(c)
    }
  }
  if self.peek() != '"' {
    raise SyntaxError("unterminated string")
  }
  ignore(self.advance())
  sb.to_string()
}

fn GqlParser::parse_value(self : GqlParser) -> GqlValue raise GqlParseError {
  self.skip_ignored()
  let c = self.peek()
  if c == '$' {
    ignore(self.advance())
    return VVar(self.parse_name())
  }
  if c == '"' {
    return VStr(self.parse_string_lit())
  }
  if c == '[' {
    ignore(self.advance())
    let xs : Array[GqlValue] = []
    self.skip_ignored()
    while !self.eof() && self.peek() != ']' {
      xs.push(self.parse_value())
      self.skip_ignored()
    }
    self.expect(']')
    return VList(xs)
  }
  if c == '{' {
    ignore(self.advance())
    let fields : Array[(String, GqlValue)] = []
    self.skip_ignored()
    while !self.eof() && self.peek() != '}' {
      let k = self.parse_name()
      self.expect(':')
      let v = self.parse_value()
      fields.push((k, v))
      self.skip_ignored()
    }
    self.expect('}')
    return VObj(fields)
  }
  if (c >= '0' && c <= '9') || c == '-' {
    let mut neg = false
    if c == '-' {
      neg = true
      ignore(self.advance())
    }
    let mut n = 0
    while !self.eof() && self.peek() >= '0' && self.peek() <= '9' {
      n = n * 10 + (self.advance().to_int() - '0'.to_int())
    }
    return VInt(if neg { -n } else { n })
  }
  let word = self.parse_name()
  match word {
    "true" => VBool(true)
    "false" => VBool(false)
    "null" => VNull
    _ => VEnum(word)
  }
}

fn GqlParser::parse_args(self : GqlParser) -> Array[GqlArg] raise GqlParseError {
  self.skip_ignored()
  if self.peek() != '(' {
    return []
  }
  ignore(self.advance())
  let args : Array[GqlArg] = []
  self.skip_ignored()
  while !self.eof() && self.peek() != ')' {
    let name = self.parse_name()
    self.expect(':')
    let val = self.parse_value()
    args.push({ name, val })
    self.skip_ignored()
  }
  self.expect(')')
  args
}

fn GqlParser::parse_directives(self : GqlParser) -> Array[GqlDirective] raise GqlParseError {
  let dirs : Array[GqlDirective] = []
  while true {
    self.skip_ignored()
    if self.peek() != '@' {
      break
    }
    ignore(self.advance())
    let name = self.parse_name()
    let args = self.parse_args()
    dirs.push({ name, args })
  }
  dirs
}

fn GqlParser::parse_type_ref(self : GqlParser) -> String raise GqlParseError {
  self.skip_ignored()
  let sb = StringBuilder()
  if self.peek() == '[' {
    ignore(self.advance())
    sb.write_char('[')
    sb.write_string(self.parse_type_ref())
    self.expect(']')
    sb.write_char(']')
  } else {
    sb.write_string(self.parse_name())
  }
  self.skip_ignored()
  if self.peek() == '!' {
    ignore(self.advance())
    sb.write_char('!')
  }
  sb.to_string()
}

fn GqlParser::parse_selection_set(self : GqlParser) -> Array[Selection] raise GqlParseError {
  self.expect('{')
  let sels : Array[Selection] = []
  while true {
    self.skip_ignored()
    if self.eof() {
      raise SyntaxError("unexpected EOF in selection set")
    }
    if self.peek() == '}' {
      ignore(self.advance())
      break
    }
    if self.peek() == '.' && self.peek_at(1) == '.' && self.peek_at(2) == '.' {
      self.pos = self.pos + 3
      self.skip_ignored()
      if self.peek() == '{' {
        let dirs = self.parse_directives()
        let inner = self.parse_selection_set()
        sels.push(InlineFragment({ type_cond: None, directives: dirs, selections: inner }))
      } else if self.peek() == '@' {
        let dirs = self.parse_directives()
        let inner = self.parse_selection_set()
        sels.push(InlineFragment({ type_cond: None, directives: dirs, selections: inner }))
      } else {
        let word = self.parse_name()
        if word == "on" {
          let tc = self.parse_name()
          let dirs = self.parse_directives()
          let inner = self.parse_selection_set()
          sels.push(InlineFragment({ type_cond: Some(tc), directives: dirs, selections: inner }))
        } else {
          let dirs = self.parse_directives()
          sels.push(FragmentSpread({ name: word, directives: dirs }))
        }
      }
    } else {
      let first = self.parse_name()
      self.skip_ignored()
      let (alias_name, field_name) = if self.peek() == ':' {
        ignore(self.advance())
        (Some(first), self.parse_name())
      } else {
        (None, first)
      }
      let args = self.parse_args()
      let directives = self.parse_directives()
      self.skip_ignored()
      let selections = if self.peek() == '{' {
        self.parse_selection_set()
      } else {
        []
      }
      sels.push(Field({ alias_name, name: field_name, args, directives, selections }))
    }
  }
  sels
}

fn GqlParser::parse_var_defs(self : GqlParser) -> Array[VarDef] raise GqlParseError {
  self.skip_ignored()
  if self.peek() != '(' {
    return []
  }
  ignore(self.advance())
  let defs : Array[VarDef] = []
  self.skip_ignored()
  while !self.eof() && self.peek() != ')' {
    self.expect('$')
    let name = self.parse_name()
    self.expect(':')
    let type_name = self.parse_type_ref()
    self.skip_ignored()
    let default_val = if self.peek() == '=' {
      ignore(self.advance())
      Some(self.parse_value())
    } else {
      None
    }
    defs.push({ name, type_name, default_val })
    self.skip_ignored()
  }
  self.expect(')')
  defs
}

pub fn parse_graphql(src : String) -> Document raise GqlParseError {
  let p = GqlParser::new(src)
  let operations : Array[OperationDef] = []
  let fragments : Array[FragmentDef] = []
  while true {
    p.skip_ignored()
    if p.eof() {
      break
    }
    if p.peek() == '{' {
      let sels = p.parse_selection_set()
      operations.push({ op_type: "query", name: None, vars: [], directives: [], selections: sels })
    } else {
      let kw = p.parse_name()
      if kw == "fragment" {
        let fname = p.parse_name()
        let on_kw = p.parse_name()
        if on_kw != "on" {
          raise SyntaxError("expected 'on' in fragment")
        }
        let tc = p.parse_name()
        let dirs = p.parse_directives()
        let sels = p.parse_selection_set()
        fragments.push({ name: fname, type_cond: tc, directives: dirs, selections: sels })
      } else if kw == "query" || kw == "mutation" {
        p.skip_ignored()
        let name = if is_name_start(p.peek()) { Some(p.parse_name()) } else { None }
        let vars = p.parse_var_defs()
        let dirs = p.parse_directives()
        let sels = p.parse_selection_set()
        operations.push({ op_type: kw, name, vars, directives: dirs, selections: sels })
      } else {
        raise SyntaxError("unexpected top-level keyword: " + kw)
      }
    }
  }
  { operations, fragments }
}
