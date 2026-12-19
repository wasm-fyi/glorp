// R5RS S-Expression Reader (lexer + recursive-descent parser into WasmGC Cons trees).
// Supports: lists, dotted pairs, vectors `#(...)`, booleans `#t`/`#f`, signed fixnums,
// strings with escapes, `;` line comments, `'`, `` ` ``, `,`, `,@`.

priv struct Reader {
  chars : Array[Int]
  mut pos : Int
  syms : SymbolTable
  metrics : VmMetrics
}

fn Reader::new(src : String, syms : SymbolTable, metrics : VmMetrics) -> Reader {
  let chars : Array[Int] = []
  for ch in src {
    chars.push(ch.to_int())
  }
  { chars, pos: 0, syms, metrics }
}

fn is_space(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn is_delim(c : Int) -> Bool {
  c == 0 || is_space(c) || c == 40 || c == 41 || c == 59 || c == 34 || c == 39 || c == 96 || c == 44
}

fn is_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn Reader::skip_ws_and_comments(self : Reader) -> Unit {
  let n = self.chars.length()
  while self.pos < n {
    let c = self.chars[self.pos]
    if is_space(c) {
      self.pos = self.pos + 1
    } else if c == 59 { // ';' line comment
      while self.pos < n && self.chars[self.pos] != 10 {
        self.pos = self.pos + 1
      }
    } else {
      break
    }
  }
}

fn Reader::peek(self : Reader) -> Int {
  self.skip_ws_and_comments()
  if self.pos >= self.chars.length() {
    0
  } else {
    self.chars[self.pos]
  }
}

fn Reader::read_string(self : Reader) -> SVal raise SchemeError {
  self.pos = self.pos + 1 // skip '"'
  let sb = StringBuilder()
  let n = self.chars.length()
  while self.pos < n {
    let c = self.chars[self.pos]
    self.pos = self.pos + 1
    if c == 34 { // '"'
      return VStr(sb.to_string())
    }
    if c == 92 && self.pos < n { // '\\'
      let esc = self.chars[self.pos]
      self.pos = self.pos + 1
      if esc == 110 {
        sb.write_char('\n')
      } else if esc == 116 {
        sb.write_char('\t')
      } else {
        sb.write_char(esc.unsafe_to_char())
      }
    } else {
      sb.write_char(c.unsafe_to_char())
    }
  }
  raise SyntaxError("unterminated string literal")
}

fn try_parse_int(s : String) -> Int? {
  let n = s.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  let c0 = s[0].to_int()
  if c0 == 45 || c0 == 43 { // '-' or '+'
    if n == 1 {
      return None
    }
    neg = c0 == 45
    i = 1
  }
  let mut val = 0
  while i < n {
    let c = s[i].to_int()
    if !is_digit(c) {
      return None
    }
    val = val * 10 + (c - 48)
    i = i + 1
  }
  Some(if neg { -val } else { val })
}

fn Reader::read_atom(self : Reader) -> SVal {
  let sb = StringBuilder()
  let n = self.chars.length()
  while self.pos < n && !is_delim(self.chars[self.pos]) {
    sb.write_char(self.chars[self.pos].unsafe_to_char())
    self.pos = self.pos + 1
  }
  let tok = sb.to_string()
  match try_parse_int(tok) {
    Some(num) => fixnum(num)
    None => VSym(self.syms.intern(tok))
  }
}

fn Reader::read_list(self : Reader) -> SVal raise SchemeError {
  self.pos = self.pos + 1 // skip '('
  let items : Array[SVal] = []
  let mut tail : SVal = VNil
  while true {
    let c = self.peek()
    if c == 0 {
      raise SyntaxError("unexpected EOF inside list")
    }
    if c == 41 { // ')'
      self.pos = self.pos + 1
      break
    }
    // Check for dotted pair `.`
    if c == 46 &&
      (self.pos + 1 >= self.chars.length() || is_delim(self.chars[self.pos + 1])) {
      self.pos = self.pos + 1
      tail = self.read_datum()
      if self.peek() != 41 {
        raise SyntaxError("expected ')' after dotted pair tail")
      }
      self.pos = self.pos + 1
      break
    }
    items.push(self.read_datum())
  }
  let mut acc = tail
  let mut i = items.length() - 1
  while i >= 0 {
    acc = make_cons(items[i], acc, self.metrics)
    i = i - 1
  }
  acc
}

fn Reader::read_vector(self : Reader) -> SVal raise SchemeError {
  self.pos = self.pos + 1 // skip '('
  let items : Array[SVal] = []
  while true {
    let c = self.peek()
    if c == 0 {
      raise SyntaxError("unexpected EOF inside vector")
    }
    if c == 41 {
      self.pos = self.pos + 1
      break
    }
    items.push(self.read_datum())
  }
  VVec(items)
}

fn Reader::read_datum(self : Reader) -> SVal raise SchemeError {
  let c = self.peek()
  if c == 0 {
    raise SyntaxError("unexpected EOF")
  }
  if c == 40 { // '('
    return self.read_list()
  }
  if c == 41 { // ')'
    raise SyntaxError("unexpected ')'")
  }
  if c == 34 { // '"'
    return self.read_string()
  }
  if c == 39 { // '\'' quote
    self.pos = self.pos + 1
    let d = self.read_datum()
    return make_cons(
      VSym(self.syms.sym_quote),
      make_cons(d, VNil, self.metrics),
      self.metrics,
    )
  }
  if c == 96 { // '`' quasiquote
    self.pos = self.pos + 1
    let d = self.read_datum()
    return make_cons(
      VSym(self.syms.sym_quasiquote),
      make_cons(d, VNil, self.metrics),
      self.metrics,
    )
  }
  if c == 44 { // ',' unquote or ',@' unquote-splicing
    self.pos = self.pos + 1
    if self.pos < self.chars.length() && self.chars[self.pos] == 64 {
      self.pos = self.pos + 1
      let d = self.read_datum()
      return make_cons(
        VSym(self.syms.sym_unquote_splicing),
        make_cons(d, VNil, self.metrics),
        self.metrics,
      )
    } else {
      let d = self.read_datum()
      return make_cons(
        VSym(self.syms.sym_unquote),
        make_cons(d, VNil, self.metrics),
        self.metrics,
      )
    }
  }
  if c == 35 { // '#' -> #t, #f, #(vec)
    self.pos = self.pos + 1
    if self.pos >= self.chars.length() {
      raise SyntaxError("dangling '#'")
    }
    let next = self.chars[self.pos]
    if next == 116 { // 't'
      self.pos = self.pos + 1
      return VBool(true)
    }
    if next == 102 { // 'f'
      self.pos = self.pos + 1
      return VBool(false)
    }
    if next == 40 { // '(' vector literal
      return self.read_vector()
    }
    raise SyntaxError("unknown '#' dispatch")
  }
  self.read_atom()
}

pub fn read_program(
  src : String,
  syms : SymbolTable,
  metrics : VmMetrics,
) -> Array[SVal] raise SchemeError {
  let r = Reader::new(src, syms, metrics)
  let out : Array[SVal] = []
  while r.peek() != 0 {
    out.push(r.read_datum())
  }
  out
}
