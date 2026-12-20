///|
pub enum STokKind {
  Eof
  IriRef(String)
  PName(String, String) // prefix, local
  Var(String)
  BlankNode(String)
  LangTag(String)
  StrLit(String)
  IntLit(Int64)
  DecLit(String)
  Ident(String)
  // Keywords
  KwBase
  KwPrefix
  KwSelect
  KwConstruct
  KwAsk
  KwDistinct
  KwReduced
  KwFrom
  KwNamed
  KwWhere
  KwOptional
  KwUnion
  KwGraph
  KwMinus
  KwFilter
  KwBind
  KwAs
  KwExists
  KwNot
  KwIn
  KwValues
  KwUndef
  KwGroup
  KwHaving
  KwOrder
  KwBy
  KwAsc
  KwDesc
  KwLimit
  KwOffset
  KwTrue
  KwFalse
  KwA // lowercase `a` rdf:type shorthand
  // Punctuation & Operators
  LBrace
  RBrace
  LParen
  RParen
  LBracket
  RBracket
  Dot
  Semi
  Comma
  Slash
  Pipe
  Caret
  Star
  Plus
  Question
  Bang
  CaretCaret // ^^
  AmpAmp
  PipePipe
  Eq
  NotEq
  Lt
  LtEq
  Gt
  GtEq
  MinusOp
}

///|
pub struct STok {
  kind : STokKind
  line : Int
  col : Int
}

///|
fn ascii_upper(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i]
    if c >= 'a' && c <= 'z' {
      sb.write_char(Int::unsafe_to_char(c.to_int() - 32))
    } else {
      sb.write_char(Int::unsafe_to_char(c.to_int()))
    }
  }
  sb.to_string()
}

///|
fn is_pn_chars_base(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c.to_int() >= 0xC0
}

///|
fn is_pn_chars(c : UInt16) -> Bool {
  is_pn_chars_base(c) || (c >= '0' && c <= '9') || c == '_' || c == '-'
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn sparql_kw(s : String) -> STokKind {
  if s == "a" {
    return KwA
  }
  match ascii_upper(s) {
    "BASE" => KwBase
    "PREFIX" => KwPrefix
    "SELECT" => KwSelect
    "CONSTRUCT" => KwConstruct
    "ASK" => KwAsk
    "DISTINCT" => KwDistinct
    "REDUCED" => KwReduced
    "FROM" => KwFrom
    "NAMED" => KwNamed
    "WHERE" => KwWhere
    "OPTIONAL" => KwOptional
    "UNION" => KwUnion
    "GRAPH" => KwGraph
    "MINUS" => KwMinus
    "FILTER" => KwFilter
    "BIND" => KwBind
    "AS" => KwAs
    "EXISTS" => KwExists
    "NOT" => KwNot
    "IN" => KwIn
    "VALUES" => KwValues
    "UNDEF" => KwUndef
    "GROUP" => KwGroup
    "HAVING" => KwHaving
    "ORDER" => KwOrder
    "BY" => KwBy
    "ASC" => KwAsc
    "DESC" => KwDesc
    "LIMIT" => KwLimit
    "OFFSET" => KwOffset
    "TRUE" => KwTrue
    "FALSE" => KwFalse
    _ => Ident(s)
  }
}

///|
pub fn lex_sparql(src : String) -> Array[STok] raise SparqlError {
  let out : Array[STok] = []
  let n = src.length()
  let mut i = 0
  let mut line = 1
  let mut col = 1

  while i < n {
    let c = src[i]
    if c == ' ' || c == '\t' || c == '\r' {
      i += 1
      col += 1
      continue
    }
    if c == '\n' {
      i += 1
      line += 1
      col = 1
      continue
    }
    if c == '#' {
      while i < n && src[i] != '\n' {
        i += 1
        col += 1
      }
      continue
    }

    let tl = line
    let tc = col

    // IRIREF `<...>` vs `<` / `<=`
    if c == '<' {
      // Check if it looks like an IRIREF (contains no spaces/newlines before `>`, or starts with scheme/relative)
      let mut j = i + 1
      let mut is_iri = false
      while j < n {
        let ch = src[j]
        if ch == '>' {
          is_iri = j > i + 1
          break
        }
        if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '<' {
          break
        }
        j += 1
      }
      if is_iri {
        let sb = StringBuilder(capacity=32)
        i += 1
        col += 1
        while i < n && src[i] != '>' {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        i += 1
        col += 1
        out.push({ kind: IriRef(sb.to_string()), line: tl, col: tc })
        continue
      }
      if i + 1 < n && src[i + 1] == '=' {
        out.push({ kind: LtEq, line: tl, col: tc })
        i += 2
        col += 2
      } else {
        out.push({ kind: Lt, line: tl, col: tc })
        i += 1
        col += 1
      }
      continue
    }

    // Variables `?foo` / `$foo`
    if c == '?' || c == '$' {
      if i + 1 < n && (is_pn_chars_base(src[i + 1]) || is_digit(src[i + 1]) || src[i + 1] == '_') {
        i += 1
        col += 1
        let sb = StringBuilder(capacity=16)
        while i < n && (is_pn_chars(src[i])) {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        out.push({ kind: Var(sb.to_string()), line: tl, col: tc })
        continue
      }
      out.push({ kind: Question, line: tl, col: tc })
      i += 1
      col += 1
      continue
    }

    // LangTag `@en` or `@en-US`
    if c == '@' {
      i += 1
      col += 1
      let sb = StringBuilder(capacity=8)
      while i < n && (is_pn_chars_base(src[i]) || is_digit(src[i]) || src[i] == '-') {
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: LangTag(sb.to_string()), line: tl, col: tc })
      continue
    }

    // Blank node `_:label`
    if c == '_' && i + 1 < n && src[i + 1] == ':' {
      i += 2
      col += 2
      let sb = StringBuilder(capacity=16)
      while i < n && (is_pn_chars(src[i]) || src[i] == '.') {
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: BlankNode(sb.to_string()), line: tl, col: tc })
      continue
    }

    // String literals `"..."` / `'...'` / `"""..."""`
    if c == '"' || c == '\'' {
      let quote = c
      let is_triple = i + 2 < n && src[i + 1] == quote && src[i + 2] == quote
      if is_triple {
        i += 3
        col += 3
      } else {
        i += 1
        col += 1
      }
      let sb = StringBuilder(capacity=32)
      let mut closed = false
      while i < n {
        if is_triple {
          if i + 2 < n && src[i] == quote && src[i + 1] == quote && src[i + 2] == quote {
            i += 3
            col += 3
            closed = true
            break
          }
        } else if src[i] == quote {
          i += 1
          col += 1
          closed = true
          break
        }
        if src[i] == '\\' && i + 1 < n {
          i += 1
          col += 1
          let esc = src[i]
          match esc {
            'n' => sb.write_char('\n')
            't' => sb.write_char('\t')
            'r' => sb.write_char('\r')
            _ => sb.write_char(Int::unsafe_to_char(esc.to_int()))
          }
          i += 1
          col += 1
        } else {
          if src[i] == '\n' {
            line += 1
            col = 1
          } else {
            col += 1
          }
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
        }
      }
      if !closed {
        raise SparqlLexError("unterminated string", tl, tc)
      }
      out.push({ kind: StrLit(sb.to_string()), line: tl, col: tc })
      continue
    }

    // Numbers
    if is_digit(c) {
      let sb = StringBuilder(capacity=16)
      let mut is_dec = false
      let mut val : Int64 = 0L
      while i < n && is_digit(src[i]) {
        val = val * 10L + (src[i].to_int() - '0'.to_int()).to_int64()
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      if i + 1 < n && src[i] == '.' && is_digit(src[i + 1]) {
        is_dec = true
        sb.write_char('.')
        i += 1
        col += 1
        while i < n && is_digit(src[i]) {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
      }
      if i < n && (src[i] == 'e' || src[i] == 'E') {
        is_dec = true
        sb.write_char('e')
        i += 1
        col += 1
        if i < n && (src[i] == '+' || src[i] == '-') {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        while i < n && is_digit(src[i]) {
          sb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
      }
      if is_dec {
        out.push({ kind: DecLit(sb.to_string()), line: tl, col: tc })
      } else {
        out.push({ kind: IntLit(val), line: tl, col: tc })
      }
      continue
    }

    // Empty prefix `:` -> PName("", local)
    if c == ':' {
      i += 1
      col += 1
      let lsb = StringBuilder(capacity=16)
      while i < n && (is_pn_chars(src[i]) || src[i] == '.') {
        if src[i] == '.' && (i + 1 >= n || !is_pn_chars(src[i + 1])) {
          break
        }
        lsb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      out.push({ kind: PName("", lsb.to_string()), line: tl, col: tc })
      continue
    }

    // Identifiers, keywords, and `prefix:local`
    if is_pn_chars_base(c) {
      let sb = StringBuilder(capacity=24)
      while i < n && is_pn_chars(src[i]) {
        sb.write_char(Int::unsafe_to_char(src[i].to_int()))
        i += 1
        col += 1
      }
      if i < n && src[i] == ':' {
        let prefix = sb.to_string()
        i += 1
        col += 1
        let lsb = StringBuilder(capacity=24)
        while i < n && (is_pn_chars(src[i]) || src[i] == '.') {
          if src[i] == '.' && (i + 1 >= n || !is_pn_chars(src[i + 1])) {
            break
          }
          lsb.write_char(Int::unsafe_to_char(src[i].to_int()))
          i += 1
          col += 1
        }
        out.push({ kind: PName(prefix, lsb.to_string()), line: tl, col: tc })
      } else {
        out.push({ kind: sparql_kw(sb.to_string()), line: tl, col: tc })
      }
      continue
    }

    // Multi-char operators
    if c == '^' && i + 1 < n && src[i + 1] == '^' {
      out.push({ kind: CaretCaret, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '&' && i + 1 < n && src[i + 1] == '&' {
      out.push({ kind: AmpAmp, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '|' && i + 1 < n && src[i + 1] == '|' {
      out.push({ kind: PipePipe, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '!' && i + 1 < n && src[i + 1] == '=' {
      out.push({ kind: NotEq, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }
    if c == '>' && i + 1 < n && src[i + 1] == '=' {
      out.push({ kind: GtEq, line: tl, col: tc })
      i += 2
      col += 2
      continue
    }

    let kind = match c {
      '{' => LBrace
      '}' => RBrace
      '(' => LParen
      ')' => RParen
      '[' => LBracket
      ']' => RBracket
      '.' => Dot
      ';' => Semi
      ',' => Comma
      '/' => Slash
      '|' => Pipe
      '^' => Caret
      '*' => Star
      '+' => Plus
      '?' => Question
      '!' => Bang
      '=' => Eq
      '>' => Gt
      '-' => MinusOp
      _ => raise SparqlLexError("unexpected char in SPARQL", tl, tc)
    }
    out.push({ kind, line: tl, col: tc })
    i += 1
    col += 1
  }

  out.push({ kind: Eof, line, col })
  out
}
