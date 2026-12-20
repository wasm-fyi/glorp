///|
pub struct Reader {
  toks : Array[LispTok]
  mut idx : Int
  syms : SymbolTable
}

///|
pub fn Reader::new(toks : Array[LispTok], syms : SymbolTable) -> Reader {
  { toks, idx: 0, syms }
}

///|
fn Reader::has_more(self : Reader) -> Bool {
  self.idx < self.toks.length()
}

///|
fn Reader::peek(self : Reader) -> LispTokKind? {
  if self.idx < self.toks.length() {
    Some(self.toks[self.idx].kind)
  } else {
    None
  }
}

///|
fn Reader::next(self : Reader) -> LispTokKind? {
  if self.idx < self.toks.length() {
    let k = self.toks[self.idx].kind
    self.idx += 1
    Some(k)
  } else {
    None
  }
}

///|
fn Reader::read_list(self : Reader, close_is_bracket : Bool) -> SExpr {
  // Build cons chain forward using a tail pointer, then handle `. cdr`
  let head_sentinel : ConsCell = { car: Nil, cdr: Nil }
  let mut tail = head_sentinel
  while true {
    match self.peek() {
      None => break
      Some(RParen) => {
        if !close_is_bracket {
          ignore(self.next())
        }
        break
      }
      Some(RBracket) => {
        if close_is_bracket {
          ignore(self.next())
        }
        break
      }
      Some(Dot) => {
        ignore(self.next())
        let dotted_tail = self.read_form()
        tail.cdr = dotted_tail
        match self.peek() {
          Some(RParen) if !close_is_bracket => ignore(self.next())
          Some(RBracket) if close_is_bracket => ignore(self.next())
          _ => ()
        }
        break
      }
      _ => {
        let item = self.read_form()
        let node : ConsCell = { car: item, cdr: Nil }
        tail.cdr = Cons(node)
        tail = node
      }
    }
  }
  head_sentinel.cdr
}

///|
pub fn Reader::read_form(self : Reader) -> SExpr {
  match self.next() {
    None => Nil
    Some(LParen) => self.read_list(false)
    Some(LBracket) => self.read_list(true)
    Some(HashParen) => {
      let elems : Array[SExpr] = []
      while true {
        match self.peek() {
          None => break
          Some(RParen) => {
            ignore(self.next())
            break
          }
          _ => elems.push(self.read_form())
        }
      }
      Vector(elems)
    }
    Some(HashU8Paren) => {
      let bytes : Array[Int] = []
      while true {
        match self.peek() {
          None => break
          Some(RParen) => {
            ignore(self.next())
            break
          }
          _ =>
            match self.read_form() {
              Fixnum(v) => bytes.push(v.to_int() & 0xFF)
              _ => bytes.push(0)
            }
        }
      }
      ByteVector(bytes)
    }
    Some(Quote) => list2(Symbol(self.syms.sym_quote), self.read_form())
    Some(Quasiquote) => list2(Symbol(self.syms.sym_quasiquote), self.read_form())
    Some(Unquote) => list2(Symbol(self.syms.sym_unquote), self.read_form())
    Some(UnquoteSplicing) =>
      list2(Symbol(self.syms.sym_unquote_splicing), self.read_form())
    Some(SymTok(name)) => Symbol(self.syms.intern(name))
    Some(StrTok(s)) => Str(s)
    Some(IntTok(n)) => Fixnum(n)
    Some(FloatTok(f)) => FloatNum(f)
    Some(BoolTok(b)) => BoolLit(b)
    Some(CharTok(c)) => CharLit(c)
    Some(RParen) | Some(RBracket) | Some(Dot) => Nil
  }
}

///|
pub fn read_all_forms(src : String, syms : SymbolTable) -> Array[SExpr] {
  let toks = lex_sexpr(src)
  let r = Reader::new(toks, syms)
  let forms : Array[SExpr] = []
  while r.has_more() {
    forms.push(r.read_form())
  }
  forms
}
