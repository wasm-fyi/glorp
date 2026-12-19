// Recursive CSS3 Parser with WasmGC `exceptions` recovery + var() & calc() evaluator

priv struct CssParser {
  tokens : Array[CssToken]
  mut pos : Int
  errors : Array[String]
}

fn CssParser::new(tokens : Array[CssToken]) -> CssParser {
  { tokens, pos: 0, errors: [] }
}

fn CssParser::peek(self : CssParser) -> CssToken {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    { kind: Eof, line: 0, col: 0 }
  }
}

fn CssParser::advance(self : CssParser) -> CssToken {
  let t = self.peek()
  if self.pos < self.tokens.length() {
    self.pos = self.pos + 1
  }
  t
}

fn CssParser::skip_ws(self : CssParser) -> Unit {
  while true {
    match self.peek().kind {
      Whitespace => {
        let _ = self.advance()
      }
      _ => break
    }
  }
}

fn CssParser::recover_to_decl_end(self : CssParser) -> Unit {
  let mut depth = 0
  while true {
    match self.peek().kind {
      Eof => break
      LBrace | LParen => {
        depth = depth + 1
        let _ = self.advance()
      }
      RBrace =>
        if depth == 0 {
          break
        } else {
          depth = depth - 1
          let _ = self.advance()
        }
      RParen => {
        if depth > 0 {
          depth = depth - 1
        }
        let _ = self.advance()
      }
      Semicolon => {
        let _ = self.advance()
        if depth == 0 {
          break
        }
      }
      _ => {
        let _ = self.advance()
      }
    }
  }
}

fn CssParser::recover_to_rule_end(self : CssParser) -> Unit {
  let mut depth = 0
  while true {
    match self.peek().kind {
      Eof => break
      LBrace => {
        depth = depth + 1
        let _ = self.advance()
      }
      RBrace => {
        let _ = self.advance()
        if depth <= 1 {
          break
        }
        depth = depth - 1
      }
      Semicolon => {
        let _ = self.advance()
        if depth == 0 {
          break
        }
      }
      _ => {
        let _ = self.advance()
      }
    }
  }
}

fn CssParser::parse_calc_atom(self : CssParser) -> CalcNode raise CssSyntaxError {
  self.skip_ws()
  let t = self.peek()
  match t.kind {
    Number(v) => {
      let _ = self.advance()
      CalcLit(v, "")
    }
    Percentage(v) => {
      let _ = self.advance()
      CalcLit(v, "%")
    }
    Dimension(v, u) => {
      let _ = self.advance()
      CalcLit(v, u)
    }
    Function(name) => {
      let _ = self.advance()
      if name == "var" {
        self.skip_ws()
        let var_name = match self.advance().kind {
          Ident(s) => s
          _ => raise InvalidDecl(t.line, t.col, "expected custom property in var()")
        }
        self.skip_ws()
        let fallback = match self.peek().kind {
          Comma => {
            let _ = self.advance()
            Some(self.parse_calc_add())
          }
          _ => None
        }
        self.skip_ws()
        match self.peek().kind {
          RParen => {
            let _ = self.advance()
          }
          _ => ()
        }
        CalcVar(var_name, fallback)
      } else {
        let inner = self.parse_calc_add()
        self.skip_ws()
        match self.peek().kind {
          RParen => {
            let _ = self.advance()
          }
          _ => ()
        }
        inner
      }
    }
    LParen => {
      let _ = self.advance()
      let inner = self.parse_calc_add()
      self.skip_ws()
      match self.peek().kind {
        RParen => {
          let _ = self.advance()
        }
        _ => ()
      }
      inner
    }
    _ => raise InvalidDecl(t.line, t.col, "unexpected token in calc()")
  }
}

fn CssParser::parse_calc_mul(self : CssParser) -> CalcNode raise CssSyntaxError {
  let mut left = self.parse_calc_atom()
  while true {
    self.skip_ws()
    match self.peek().kind {
      Delim(42) => {
        let _ = self.advance()
        let right = self.parse_calc_atom()
        left = CalcMul(left, right)
      }
      Delim(47) => {
        let _ = self.advance()
        let right = self.parse_calc_atom()
        left = CalcDiv(left, right)
      }
      _ => break
    }
  }
  left
}

fn CssParser::parse_calc_add(self : CssParser) -> CalcNode raise CssSyntaxError {
  let mut left = self.parse_calc_mul()
  while true {
    self.skip_ws()
    match self.peek().kind {
      Delim(43) => {
        let _ = self.advance()
        let right = self.parse_calc_mul()
        left = CalcAdd(left, right)
      }
      Delim(45) => {
        let _ = self.advance()
        let right = self.parse_calc_mul()
        left = CalcSub(left, right)
      }
      _ => break
    }
  }
  left
}

fn CssParser::parse_value_item(self : CssParser) -> CssValue raise CssSyntaxError {
  let t = self.advance()
  match t.kind {
    Ident(s) => Keyword(s)
    Number(v) => Num(v)
    Dimension(v, u) => Dim(v, u)
    Percentage(v) => Pct(v)
    Hash(h) => ColorHex(h)
    Str(s) => StrVal(s)
    Delim(c) => {
      let buf = StringBuilder(capacity=2)
      buf.write_char(c.unsafe_to_char())
      Keyword(buf.to_string())
    }
    Function(name) =>
      if name == "calc" {
        let expr = self.parse_calc_add()
        self.skip_ws()
        match self.peek().kind {
          RParen => {
            let _ = self.advance()
          }
          _ => raise InvalidDecl(t.line, t.col, "unclosed calc()")
        }
        CalcExpr(expr)
      } else if name == "var" {
        self.skip_ws()
        let vname = match self.advance().kind {
          Ident(s) => s
          _ => raise InvalidDecl(t.line, t.col, "expected --var name")
        }
        self.skip_ws()
        let fb = match self.peek().kind {
          Comma => {
            let _ = self.advance()
            self.skip_ws()
            Some(self.parse_value_item())
          }
          _ => None
        }
        self.skip_ws()
        match self.peek().kind {
          RParen => {
            let _ = self.advance()
          }
          _ => ()
        }
        VarRef(vname, fb)
      } else {
        let args : Array[CssValue] = []
        while true {
          self.skip_ws()
          match self.peek().kind {
            RParen | Eof => {
              let _ = self.advance()
              break
            }
            Comma => {
              let _ = self.advance()
            }
            _ => args.push(self.parse_value_item())
          }
        }
        FuncCall(name, args)
      }
    _ => raise InvalidDecl(t.line, t.col, "unexpected token in CSS value")
  }
}

fn CssParser::parse_declaration(self : CssParser) -> Declaration raise CssSyntaxError {
  self.skip_ws()
  let t = self.advance()
  let prop = match t.kind {
    Ident(name) => name
    _ => raise InvalidDecl(t.line, t.col, "expected property name")
  }
  self.skip_ws()
  match self.peek().kind {
    Colon => {
      let _ = self.advance()
    }
    _ => raise InvalidDecl(t.line, t.col, "expected ':' after property")
  }
  let values : Array[CssValue] = []
  let mut important = false
  while true {
    self.skip_ws()
    match self.peek().kind {
      Semicolon => {
        let _ = self.advance()
        break
      }
      RBrace | Eof => break
      Comma => {
        let _ = self.advance()
      }
      Delim(33) => {
        let _ = self.advance()
        self.skip_ws()
        match self.peek().kind {
          Ident(kw) =>
            if kw == "important" {
              let _ = self.advance()
              important = true
            }
          _ => ()
        }
      }
      _ => values.push(self.parse_value_item())
    }
  }
  if values.length() == 0 {
    raise InvalidDecl(t.line, t.col, "empty declaration value")
  }
  { prop, values, important }
}

fn CssParser::parse_declarations_in_block(self : CssParser) -> Array[Declaration] {
  let decls : Array[Declaration] = []
  while true {
    self.skip_ws()
    match self.peek().kind {
      RBrace | Eof => break
      Semicolon => {
        let _ = self.advance()
      }
      _ =>
        try {
          decls.push(self.parse_declaration())
        } catch {
          InvalidDecl(line, col, msg) => {
            self.errors.push("decl(\{line}:\{col}): \{msg}")
            self.recover_to_decl_end()
          }
          _ => self.recover_to_decl_end()
        }
    }
  }
  decls
}

fn CssParser::parse_selectors(self : CssParser) -> Array[Selector] raise CssSyntaxError {
  let sels : Array[Selector] = []
  let mut cur_parts : Array[SelectorSeg] = []
  let mut spec_id = 0
  let mut spec_cls = 0
  let mut spec_typ = 0
  let mut had_ws = false

  while true {
    let t = self.peek()
    match t.kind {
      LBrace | Eof => break
      Comma => {
        let _ = self.advance()
        if cur_parts.length() > 0 {
          sels.push({ parts: cur_parts, specificity: spec_id * 10000 + spec_cls * 100 + spec_typ })
        }
        cur_parts = []
        spec_id = 0
        spec_cls = 0
        spec_typ = 0
        had_ws = false
      }
      Whitespace => {
        let _ = self.advance()
        had_ws = true
      }
      Delim(62) | Delim(43) | Delim(126) => {
        let ch = match self.advance().kind {
          Delim(x) => x
          _ => 32
        }
        if cur_parts.length() > 0 {
          cur_parts.push(SelCombinator(ch))
        }
        had_ws = false
      }
      Delim(42) => {
        let _ = self.advance()
        if had_ws && cur_parts.length() > 0 {
          cur_parts.push(SelCombinator(32))
        }
        cur_parts.push(SelUniversal)
        had_ws = false
      }
      Delim(46) => {
        let _ = self.advance()
        match self.advance().kind {
          Ident(cls) => {
            if had_ws && cur_parts.length() > 0 {
              cur_parts.push(SelCombinator(32))
            }
            cur_parts.push(SelClass(cls))
            spec_cls = spec_cls + 1
            had_ws = false
          }
          _ => raise InvalidRule(t.line, t.col, "expected class name after '.'")
        }
      }
      Hash(id) => {
        let _ = self.advance()
        if had_ws && cur_parts.length() > 0 {
          cur_parts.push(SelCombinator(32))
        }
        cur_parts.push(SelId(id))
        spec_id = spec_id + 1
        had_ws = false
      }
      Ident(tag) => {
        let _ = self.advance()
        if had_ws && cur_parts.length() > 0 {
          cur_parts.push(SelCombinator(32))
        }
        cur_parts.push(SelType(tag))
        spec_typ = spec_typ + 1
        had_ws = false
      }
      Colon => {
        let _ = self.advance()
        match self.peek().kind {
          Colon => {
            let _ = self.advance()
          }
          _ => ()
        }
        match self.advance().kind {
          Ident(p) => {
            cur_parts.push(SelPseudo(p))
            spec_cls = spec_cls + 1
          }
          Function(fn_p) => {
            let mut pdepth = 1
            while pdepth > 0 {
              match self.advance().kind {
                LParen => pdepth = pdepth + 1
                RParen | Eof => pdepth = pdepth - 1
                _ => ()
              }
            }
            cur_parts.push(SelPseudo(fn_p))
            spec_cls = spec_cls + 1
          }
          _ => raise InvalidRule(t.line, t.col, "expected pseudo-class")
        }
        had_ws = false
      }
      LBracket => {
        let _ = self.advance()
        let mut aname = ""
        let mut aval = ""
        while true {
          match self.advance().kind {
            RBracket | Eof => break
            Ident(s) => if aname == "" { aname = s } else { aval = s }
            Str(s) => aval = s
            _ => ()
          }
        }
        cur_parts.push(SelAttr(aname, aval))
        spec_cls = spec_cls + 1
        had_ws = false
      }
      _ => raise InvalidRule(t.line, t.col, "invalid token in selector")
    }
  }
  if cur_parts.length() > 0 {
    sels.push({ parts: cur_parts, specificity: spec_id * 10000 + spec_cls * 100 + spec_typ })
  }
  if sels.length() == 0 {
    let t = self.peek()
    raise InvalidRule(t.line, t.col, "empty selector")
  }
  sels
}

fn CssParser::parse_media_atom(self : CssParser) -> MediaExpr raise CssSyntaxError {
  self.skip_ws()
  let t = self.peek()
  match t.kind {
    Ident(s) => {
      let _ = self.advance()
      if s == "not" {
        MediaNot(self.parse_media_atom())
      } else {
        MediaType(s)
      }
    }
    LParen => {
      let _ = self.advance()
      self.skip_ws()
      let fname = match self.advance().kind {
        Ident(s) => s
        _ => raise InvalidMediaQuery(t.line, t.col, "expected media feature")
      }
      self.skip_ws()
      let fval = match self.peek().kind {
        Colon => {
          let _ = self.advance()
          self.skip_ws()
          Some(self.parse_value_item())
        }
        _ => None
      }
      self.skip_ws()
      match self.peek().kind {
        RParen => {
          let _ = self.advance()
        }
        _ => raise InvalidMediaQuery(t.line, t.col, "unclosed media feature")
      }
      MediaFeature(fname, fval)
    }
    _ => raise InvalidMediaQuery(t.line, t.col, "unexpected token in @media query")
  }
}

fn CssParser::parse_media_expr(self : CssParser) -> MediaExpr raise CssSyntaxError {
  let mut expr = self.parse_media_atom()
  while true {
    self.skip_ws()
    match self.peek().kind {
      Ident(kw) =>
        if kw == "and" {
          let _ = self.advance()
          expr = MediaAnd(expr, self.parse_media_atom())
        } else if kw == "or" {
          let _ = self.advance()
          expr = MediaOr(expr, self.parse_media_atom())
        } else {
          break
        }
      Comma => {
        let _ = self.advance()
        expr = MediaOr(expr, self.parse_media_atom())
      }
      _ => break
    }
  }
  expr
}

fn CssParser::parse_at_rule(self : CssParser, name : String) -> CssRule raise CssSyntaxError {
  self.skip_ws()
  let mut media : MediaExpr? = None
  let prelude_buf = StringBuilder(capacity=32)

  if name == "media" {
    media = Some(self.parse_media_expr())
  } else {
    while true {
      match self.peek().kind {
        LBrace | Semicolon | Eof => break
        Ident(s) => {
          let _ = self.advance()
          prelude_buf.write_string(s)
        }
        Function(s) => {
          let _ = self.advance()
          prelude_buf.write_string(s)
          prelude_buf.write_char('(')
        }
        Percentage(v) => {
          let _ = self.advance()
          prelude_buf.write_string(v.to_int().to_string())
          prelude_buf.write_char('%')
        }
        _ => {
          let _ = self.advance()
          prelude_buf.write_char(' ')
        }
      }
    }
  }

  self.skip_ws()
  match self.peek().kind {
    Semicolon => {
      let _ = self.advance()
      AtRule(name, media, prelude_buf.to_string(), [], [])
    }
    LBrace => {
      let _ = self.advance()
      let nested_rules : Array[CssRule] = []
      let decls : Array[Declaration] = []
      if name == "font-face" || name == "page" {
        let ds = self.parse_declarations_in_block()
        for i = 0; i < ds.length(); i = i + 1 {
          decls.push(ds[i])
        }
      } else {
        while true {
          self.skip_ws()
          match self.peek().kind {
            RBrace | Eof => break
            _ =>
              try {
                nested_rules.push(self.parse_rule())
              } catch {
                InvalidRule(l, c, m) => {
                  self.errors.push("nested-rule(\{l}:\{c}): \{m}")
                  self.recover_to_rule_end()
                }
                InvalidMediaQuery(l, c, m) => {
                  self.errors.push("nested-media(\{l}:\{c}): \{m}")
                  self.recover_to_rule_end()
                }
                InvalidDecl(l, c, m) => {
                  self.errors.push("nested-decl(\{l}:\{c}): \{m}")
                  self.recover_to_rule_end()
                }
              }
          }
        }
      }
      match self.peek().kind {
        RBrace => {
          let _ = self.advance()
        }
        _ => ()
      }
      AtRule(name, media, prelude_buf.to_string(), nested_rules, decls)
    }
    _ => {
      let t = self.peek()
      raise InvalidRule(t.line, t.col, "expected '{' or ';' in at-rule")
    }
  }
}

fn CssParser::parse_rule(self : CssParser) -> CssRule raise CssSyntaxError {
  self.skip_ws()
  match self.peek().kind {
    AtKeyword(name) => {
      let _ = self.advance()
      self.parse_at_rule(name)
    }
    _ => {
      let sels = self.parse_selectors()
      self.skip_ws()
      match self.peek().kind {
        LBrace => {
          let _ = self.advance()
        }
        _ => {
          let t = self.peek()
          raise InvalidRule(t.line, t.col, "expected '{' after selector")
        }
      }
      let decls = self.parse_declarations_in_block()
      match self.peek().kind {
        RBrace => {
          let _ = self.advance()
        }
        _ => ()
      }
      QualifiedRule(sels, decls)
    }
  }
}

fn parse_stylesheet(src : String) -> Stylesheet {
  let toks = tokenize_css(src)
  let parser = CssParser::new(toks)
  let rules : Array[CssRule] = []
  while true {
    parser.skip_ws()
    match parser.peek().kind {
      Eof => break
      _ =>
        try {
          rules.push(parser.parse_rule())
        } catch {
          InvalidRule(l, c, m) => {
            parser.errors.push("rule(\{l}:\{c}): \{m}")
            parser.recover_to_rule_end()
          }
          InvalidMediaQuery(l, c, m) => {
            parser.errors.push("media(\{l}:\{c}): \{m}")
            parser.recover_to_rule_end()
          }
          InvalidDecl(l, c, m) => {
            parser.errors.push("decl(\{l}:\{c}): \{m}")
            parser.recover_to_rule_end()
          }
        }
    }
  }
  { rules, errors: parser.errors }
}

// --- Media Query, --var(), and calc() Evaluators ---

fn eval_media(m : MediaExpr, viewport_w : Double, dark : Bool) -> Bool {
  match m {
    MediaType(t) => t == "all" || t == "screen"
    MediaNot(inner) => !eval_media(inner, viewport_w, dark)
    MediaAnd(a, b) => eval_media(a, viewport_w, dark) && eval_media(b, viewport_w, dark)
    MediaOr(a, b) => eval_media(a, viewport_w, dark) || eval_media(b, viewport_w, dark)
    MediaFeature(feat, val) =>
      if feat == "min-width" {
        match val {
          Some(Dim(px, _)) => viewport_w >= px
          _ => false
        }
      } else if feat == "max-width" {
        match val {
          Some(Dim(px, _)) => viewport_w <= px
          _ => false
        }
      } else if feat == "prefers-color-scheme" {
        match val {
          Some(Keyword(k)) => (k == "dark") == dark
          _ => false
        }
      } else {
        true
      }
  }
}

fn lookup_var_num(vars : Array[(String, Double)], name : String) -> Double? {
  let mut i = vars.length() - 1
  while i >= 0 {
    if vars[i].0 == name {
      return Some(vars[i].1)
    }
    i = i - 1
  }
  None
}

fn eval_calc(node : CalcNode, vars : Array[(String, Double)], pct_base : Double) -> Double {
  match node {
    CalcLit(v, u) =>
      if u == "%" {
        v * pct_base / 100.0
      } else if u == "rem" {
        v * 16.0
      } else {
        v
      }
    CalcAdd(a, b) => eval_calc(a, vars, pct_base) + eval_calc(b, vars, pct_base)
    CalcSub(a, b) => eval_calc(a, vars, pct_base) - eval_calc(b, vars, pct_base)
    CalcMul(a, b) => eval_calc(a, vars, pct_base) * eval_calc(b, vars, pct_base)
    CalcDiv(a, b) => {
      let d = eval_calc(b, vars, pct_base)
      if d == 0.0 { 0.0 } else { eval_calc(a, vars, pct_base) / d }
    }
    CalcVar(name, fb) =>
      match lookup_var_num(vars, name) {
        Some(v) => v
        None =>
          match fb {
            Some(f) => eval_calc(f, vars, pct_base)
            None => 0.0
          }
      }
  }
}
