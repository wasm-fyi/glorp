// Recursive-descent parsers for:
//   1. Named Lambda Calculus (`\x y. body`, `let x = e1 in e2`, app, ints)
//   2. First-order Term Rewriting Systems (`f(X, g(1)) -> h(X)`)

priv struct Lexer {
  chars : Array[Int]
  mut pos : Int
}

fn Lexer::new(src : String) -> Lexer {
  let chars : Array[Int] = []
  for ch in src {
    chars.push(ch.to_int())
  }
  { chars, pos: 0 }
}

fn is_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_upper(c : Int) -> Bool {
  c >= 65 && c <= 90
}

fn is_ident_start(c : Int) -> Bool {
  (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95
}

fn is_ident_cont(c : Int) -> Bool {
  is_ident_start(c) || is_digit(c) || c == 39
}

fn Lexer::skip_ws(self : Lexer) -> Unit {
  while self.pos < self.chars.length() && is_ws(self.chars[self.pos]) {
    self.pos = self.pos + 1
  }
}

fn Lexer::peek(self : Lexer) -> Int {
  self.skip_ws()
  if self.pos >= self.chars.length() {
    0
  } else {
    self.chars[self.pos]
  }
}

fn Lexer::read_ident(self : Lexer) -> String {
  self.skip_ws()
  let sb = StringBuilder()
  while self.pos < self.chars.length() && is_ident_cont(self.chars[self.pos]) {
    sb.write_char(self.chars[self.pos].unsafe_to_char())
    self.pos = self.pos + 1
  }
  sb.to_string()
}

fn Lexer::read_int(self : Lexer) -> Int {
  self.skip_ws()
  let mut neg = false
  if self.pos < self.chars.length() && self.chars[self.pos] == 45 {
    neg = true
    self.pos = self.pos + 1
  }
  let mut val = 0
  while self.pos < self.chars.length() && is_digit(self.chars[self.pos]) {
    val = val * 10 + (self.chars[self.pos] - 48)
    self.pos = self.pos + 1
  }
  if neg { -val } else { val }
}

fn Lexer::peek_word(self : Lexer) -> String {
  self.skip_ws()
  let saved = self.pos
  let w = self.read_ident()
  self.pos = saved
  w
}

// ============================================================================
// Lambda Calculus Parser
// ============================================================================

fn parse_lambda_expr(lex : Lexer) -> LambdaTerm {
  let c = lex.peek()
  // Lambda abstraction: \x y z. body
  if c == 92 { // '\'
    lex.pos = lex.pos + 1
    let params : Array[String] = []
    while true {
      let nc = lex.peek()
      if nc == 46 || nc == 0 { // '.'
        if nc == 46 {
          lex.pos = lex.pos + 1
        }
        break
      }
      params.push(lex.read_ident())
    }
    let mut body = parse_lambda_expr(lex)
    let mut i = params.length() - 1
    while i >= 0 {
      body = LLam(params[i], body)
      i = i - 1
    }
    return body
  }
  // Let binding: let name = rhs in body
  if is_ident_start(c) && lex.peek_word() == "let" {
    ignore(lex.read_ident())
    let name = lex.read_ident()
    if lex.peek() == 61 { // '='
      lex.pos = lex.pos + 1
    }
    let rhs = parse_lambda_expr(lex)
    if lex.peek_word() == "in" {
      ignore(lex.read_ident())
    }
    let body = parse_lambda_expr(lex)
    return LLet(name, rhs, body)
  }
  parse_lambda_app(lex)
}

fn parse_lambda_app(lex : Lexer) -> LambdaTerm {
  let mut acc = parse_lambda_atom(lex)
  while true {
    let c = lex.peek()
    if c == 0 || c == 41 || c == 61 { // EOF, ')', '='
      break
    }
    if is_ident_start(c) {
      let w = lex.peek_word()
      if w == "in" {
        break
      }
    }
    if c == 92 { // trailing lambda argument: f \x. x
      let rhs = parse_lambda_expr(lex)
      acc = LApp(acc, rhs)
      break
    }
    let arg = parse_lambda_atom(lex)
    acc = LApp(acc, arg)
  }
  acc
}

fn parse_lambda_atom(lex : Lexer) -> LambdaTerm {
  let c = lex.peek()
  if c == 40 { // '('
    lex.pos = lex.pos + 1
    let inner = parse_lambda_expr(lex)
    if lex.peek() == 41 { // ')'
      lex.pos = lex.pos + 1
    }
    return inner
  }
  if is_digit(c) {
    return LInt(lex.read_int())
  }
  let name = lex.read_ident()
  LVar(name)
}

pub fn parse_lambda(src : String) -> LambdaTerm {
  let lex = Lexer::new(src)
  parse_lambda_expr(lex)
}

// ============================================================================
// First-order Term Rewriting System (TRS) Parser
// Uppercase identifiers (`X`, `Y`, `Z`, `A`, `B`, ...) are pattern variables.
// ============================================================================

fn var_id_from_name(name : String, var_map : @hashmap.HashMap[String, Int]) -> Int {
  match var_map.get(name) {
    Some(id) => id
    None => {
      let id = var_map.length()
      var_map.set(name, id)
      id
    }
  }
}

fn parse_trs_term_with_vars(
  lex : Lexer,
  var_map : @hashmap.HashMap[String, Int],
) -> RewriteTerm {
  let c = lex.peek()
  if is_digit(c) || c == 45 {
    return RConst(lex.read_int())
  }
  let name = lex.read_ident()
  if name.length() == 0 {
    return RConst(0)
  }
  let first = name[0].to_int()
  if is_upper(first) && lex.peek() != 40 {
    return RVar(var_id_from_name(name, var_map))
  }
  let args : Array[RewriteTerm] = []
  if lex.peek() == 40 { // '('
    lex.pos = lex.pos + 1
    if lex.peek() != 41 {
      while true {
        args.push(parse_trs_term_with_vars(lex, var_map))
        if lex.peek() == 44 { // ','
          lex.pos = lex.pos + 1
        } else {
          break
        }
      }
    }
    if lex.peek() == 41 { // ')'
      lex.pos = lex.pos + 1
    }
  }
  RFun(name, args)
}

pub fn parse_trs_term(src : String) -> RewriteTerm {
  let lex = Lexer::new(src)
  let var_map : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
  parse_trs_term_with_vars(lex, var_map)
}

pub fn parse_trs_rule(name : String, src : String) -> RewriteRule {
  let lex = Lexer::new(src)
  let var_map : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
  let lhs = parse_trs_term_with_vars(lex, var_map)
  // Expect "->"
  if lex.peek() == 45 {
    lex.pos = lex.pos + 1
    if lex.pos < lex.chars.length() && lex.chars[lex.pos] == 62 {
      lex.pos = lex.pos + 1
    }
  }
  let rhs = parse_trs_term_with_vars(lex, var_map)
  { name, lhs, rhs }
}
