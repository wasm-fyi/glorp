// CSS Selectors Level 4 recursive-descent parser

pub suberror ParseError {
  InvalidSelector(String)
}

priv struct Parser {
  src : String
  len : Int
  mut pos : Int
}

fn Parser::new(src : String) -> Parser {
  { src, len: src.length(), pos: 0 }
}

fn Parser::eof(self : Parser) -> Bool {
  self.pos >= self.len
}

fn Parser::peek(self : Parser) -> Char {
  if self.pos >= self.len {
    '\u0000'
  } else {
    Int::unsafe_to_char(self.src[self.pos].to_int())
  }
}

fn Parser::peek_at(self : Parser, offset : Int) -> Char {
  let idx = self.pos + offset
  if idx < 0 || idx >= self.len {
    '\u0000'
  } else {
    Int::unsafe_to_char(self.src[idx].to_int())
  }
}

fn Parser::advance(self : Parser) -> Char {
  let ch = self.peek()
  self.pos = self.pos + 1
  ch
}

fn is_ws(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

fn is_ident_start(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '_' ||
  c == '-'
}

fn is_ident_char(c : Char) -> Bool {
  is_ident_start(c) || is_digit(c)
}

fn Parser::skip_ws(self : Parser) -> Bool {
  let start = self.pos
  while !self.eof() && is_ws(self.peek()) {
    self.pos = self.pos + 1
  }
  self.pos > start
}

fn Parser::parse_ident(self : Parser) -> String raise ParseError {
  if self.eof() || !is_ident_start(self.peek()) {
    raise InvalidSelector("expected identifier")
  }
  let sb = StringBuilder()
  while !self.eof() && is_ident_char(self.peek()) {
    sb.write_char(self.advance())
  }
  sb.to_string()
}

fn Parser::parse_string(self : Parser) -> String raise ParseError {
  let quote = self.peek()
  if quote == '"' || quote == '\'' {
    ignore(self.advance())
    let sb = StringBuilder()
    while !self.eof() && self.peek() != quote {
      let c = self.advance()
      if c == '\\' && !self.eof() {
        sb.write_char(self.advance())
      } else {
        sb.write_char(c)
      }
    }
    if self.peek() != quote {
      raise InvalidSelector("unterminated string")
    }
    ignore(self.advance())
    sb.to_string()
  } else {
    self.parse_ident()
  }
}

fn Parser::parse_attr(self : Parser) -> SimpleSelector raise ParseError {
  ignore(self.advance()) // '['
  ignore(self.skip_ws())
  let name = self.parse_ident().to_lower()
  ignore(self.skip_ws())
  if self.peek() == ']' {
    ignore(self.advance())
    return Attr(name, Exists, "", false)
  }
  let c0 = self.peek()
  let op : AttrOp = if c0 == '=' {
    ignore(self.advance())
    Exact
  } else if c0 == '~' && self.peek_at(1) == '=' {
    self.pos = self.pos + 2
    Includes
  } else if c0 == '|' && self.peek_at(1) == '=' {
    self.pos = self.pos + 2
    DashMatch
  } else if c0 == '^' && self.peek_at(1) == '=' {
    self.pos = self.pos + 2
    Prefix
  } else if c0 == '$' && self.peek_at(1) == '=' {
    self.pos = self.pos + 2
    Suffix
  } else if c0 == '*' && self.peek_at(1) == '=' {
    self.pos = self.pos + 2
    Substring
  } else {
    raise InvalidSelector("invalid attribute operator")
  }
  ignore(self.skip_ws())
  let val = self.parse_string()
  ignore(self.skip_ws())
  let mut case_insensitive = false
  if self.peek() == 'i' || self.peek() == 'I' {
    case_insensitive = true
    ignore(self.advance())
    ignore(self.skip_ws())
  } else if self.peek() == 's' || self.peek() == 'S' {
    ignore(self.advance())
    ignore(self.skip_ws())
  }
  if self.peek() != ']' {
    raise InvalidSelector("expected ']'")
  }
  ignore(self.advance())
  Attr(name, op, val, case_insensitive)
}

fn parse_int_digits(s : String, start : Int) -> (Int, Int) {
  let mut idx = start
  let mut acc = 0
  while idx < s.length() {
    let ch = Int::unsafe_to_char(s[idx].to_int())
    if is_digit(ch) {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
      idx = idx + 1
    } else {
      break
    }
  }
  (acc, idx)
}

fn parse_an_plus_b(raw : String) -> (Int, Int) raise ParseError {
  let s = raw.trim().to_owned().to_lower()
  if s == "odd" {
    return (2, 1)
  }
  if s == "even" {
    return (2, 0)
  }
  let mut idx = 0
  let n = s.length()
  if n == 0 {
    raise InvalidSelector("empty An+B")
  }
  let mut sign_a = 1
  if Int::unsafe_to_char(s[idx].to_int()) == '+' {
    idx = idx + 1
  } else if Int::unsafe_to_char(s[idx].to_int()) == '-' {
    sign_a = -1
    idx = idx + 1
  }
  let has_digits_before = idx < n && is_digit(Int::unsafe_to_char(s[idx].to_int()))
  let (num1, next_idx) = if has_digits_before {
    parse_int_digits(s, idx)
  } else {
    (1, idx)
  }
  idx = next_idx
  if idx >= n {
    if !has_digits_before {
      raise InvalidSelector("invalid An+B integer")
    }
    return (0, sign_a * num1)
  }
  let ch = Int::unsafe_to_char(s[idx].to_int())
  if ch != 'n' {
    raise InvalidSelector("expected 'n' in An+B")
  }
  let a = sign_a * num1
  idx = idx + 1
  while idx < n && is_ws(Int::unsafe_to_char(s[idx].to_int())) {
    idx = idx + 1
  }
  if idx >= n {
    return (a, 0)
  }
  let mut sign_b = 1
  let sc = Int::unsafe_to_char(s[idx].to_int())
  if sc == '+' {
    idx = idx + 1
  } else if sc == '-' {
    sign_b = -1
    idx = idx + 1
  } else {
    raise InvalidSelector("expected sign before B in An+B")
  }
  while idx < n && is_ws(Int::unsafe_to_char(s[idx].to_int())) {
    idx = idx + 1
  }
  if idx >= n || !is_digit(Int::unsafe_to_char(s[idx].to_int())) {
    raise InvalidSelector("expected digits for B in An+B")
  }
  let (b_mag, end_idx) = parse_int_digits(s, idx)
  if end_idx != n {
    raise InvalidSelector("trailing chars in An+B")
  }
  (a, sign_b * b_mag)
}

fn Parser::parse_nth_expr(self : Parser) -> NthExpr raise ParseError {
  ignore(self.skip_ws())
  let sb = StringBuilder()
  let mut depth = 0
  let mut of_list : Array[ComplexSelector]? = None
  while !self.eof() {
    let c = self.peek()
    if c == ')' && depth == 0 {
      ignore(self.advance())
      break
    }
    if c == 'o' || c == 'O' {
      let c1 = self.peek_at(1)
      let c2 = self.peek_at(2)
      if (c1 == 'f' || c1 == 'F') && is_ws(c2) && sb.to_string().trim() != "" {
        self.pos = self.pos + 2
        ignore(self.skip_ws())
        of_list = Some(self.parse_selector_list(stop_at_rparen=true))
        if self.peek() == ')' {
          ignore(self.advance())
        }
        break
      }
    }
    if c == '(' {
      depth = depth + 1
    } else if c == ')' {
      depth = depth - 1
    }
    sb.write_char(self.advance())
  }
  let (a, b) = parse_an_plus_b(sb.to_string())
  { a, b, of_list }
}

fn Parser::parse_pseudo(self : Parser) -> SimpleSelector raise ParseError {
  ignore(self.advance()) // ':'
  if self.peek() == ':' {
    ignore(self.advance())
  }
  let name = self.parse_ident().to_lower()
  if self.peek() == '(' {
    ignore(self.advance()) // '('
    let pseudo : PseudoClass = match name {
      "nth-child" => NthChild(self.parse_nth_expr())
      "nth-last-child" => NthLastChild(self.parse_nth_expr())
      "nth-of-type" => NthOfType(self.parse_nth_expr())
      "nth-last-of-type" => NthLastOfType(self.parse_nth_expr())
      "is" => {
        let list = self.parse_selector_list(stop_at_rparen=true)
        if self.peek() != ')' {
          raise InvalidSelector("expected ')' after :is")
        }
        ignore(self.advance())
        Is(list)
      }
      "where" => {
        let list = self.parse_selector_list(stop_at_rparen=true)
        if self.peek() != ')' {
          raise InvalidSelector("expected ')' after :where")
        }
        ignore(self.advance())
        Where(list)
      }
      "not" => {
        let list = self.parse_selector_list(stop_at_rparen=true)
        if self.peek() != ')' {
          raise InvalidSelector("expected ')' after :not")
        }
        ignore(self.advance())
        Not(list)
      }
      "has" => {
        let list = self.parse_selector_list(stop_at_rparen=true)
        if self.peek() != ')' {
          raise InvalidSelector("expected ')' after :has")
        }
        ignore(self.advance())
        Has(list)
      }
      _ => raise InvalidSelector("unknown functional pseudo: " + name)
    }
    Pseudo(pseudo)
  } else {
    let pseudo : PseudoClass = match name {
      "first-child" => FirstChild
      "last-child" => LastChild
      "only-child" => OnlyChild
      "first-of-type" => FirstOfType
      "last-of-type" => LastOfType
      "empty" => Empty
      "root" => Root
      "disabled" => Disabled
      "enabled" => Enabled
      "checked" => Checked
      _ => raise InvalidSelector("unknown pseudo-class: " + name)
    }
    Pseudo(pseudo)
  }
}

fn Parser::parse_compound(self : Parser) -> CompoundSelector raise ParseError {
  let simples : Array[SimpleSelector] = []
  if !self.eof() {
    let c = self.peek()
    if c == '*' {
      ignore(self.advance())
      simples.push(Universal)
    } else if is_ident_start(c) {
      let tag = self.parse_ident().to_lower()
      simples.push(Type(tag))
    }
  }
  while !self.eof() {
    let c = self.peek()
    if c == '#' {
      ignore(self.advance())
      simples.push(Id(self.parse_ident()))
    } else if c == '.' {
      ignore(self.advance())
      simples.push(Class(self.parse_ident()))
    } else if c == '[' {
      simples.push(self.parse_attr())
    } else if c == ':' {
      simples.push(self.parse_pseudo())
    } else {
      break
    }
  }
  if simples.length() == 0 {
    raise InvalidSelector("expected compound selector")
  }
  { simples, }
}

fn Parser::parse_complex(self : Parser, stop_at_rparen : Bool) -> ComplexSelector raise ParseError {
  ignore(self.skip_ws())
  let head = self.parse_compound()
  let links : Array[ComplexLink] = []
  while !self.eof() {
    let had_ws = self.skip_ws()
    if self.eof() {
      break
    }
    let c = self.peek()
    if c == ',' || (stop_at_rparen && c == ')') {
      break
    }
    let comb : Combinator = if c == '>' {
      ignore(self.advance())
      ignore(self.skip_ws())
      Child
    } else if c == '+' {
      ignore(self.advance())
      ignore(self.skip_ws())
      NextSibling
    } else if c == '~' {
      ignore(self.advance())
      ignore(self.skip_ws())
      SubsequentSibling
    } else if had_ws {
      Descendant
    } else {
      break
    }
    let next_comp = self.parse_compound()
    links.push({ combinator: comb, compound: next_comp })
  }
  { head, links }
}

fn Parser::parse_selector_list(
  self : Parser,
  stop_at_rparen~ : Bool = false,
) -> Array[ComplexSelector] raise ParseError {
  let out : Array[ComplexSelector] = []
  while true {
    ignore(self.skip_ws())
    if self.eof() || (stop_at_rparen && self.peek() == ')') {
      break
    }
    out.push(self.parse_complex(stop_at_rparen))
    ignore(self.skip_ws())
    if self.peek() == ',' {
      ignore(self.advance())
    } else {
      break
    }
  }
  if out.length() == 0 {
    raise InvalidSelector("empty selector list")
  }
  out
}

pub fn parse_css_selector(src : String) -> Array[ComplexSelector] raise ParseError {
  let p = Parser::new(src)
  let list = p.parse_selector_list()
  ignore(p.skip_ws())
  if !p.eof() {
    raise InvalidSelector("unexpected trailing token")
  }
  list
}
