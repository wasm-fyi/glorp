// openCypher Lexer (case-insensitive keywords, parameters, backtick idents, arrows, ranges)

priv enum CyTokKind {
  Ident(String)
  Param(String)
  IntLit(Int64)
  FloatLit(Double)
  StrLit(String)
  LParen
  RParen
  LBracket
  RBracket
  LBrace
  RBrace
  Colon
  Comma
  Dot
  DotDot
  Pipe
  Plus
  PlusEq
  Minus
  Star
  Slash
  Percent
  Caret
  Eq
  NotEq      // <> or !=
  RegexEq    // =~
  Lt
  LtEq
  Gt
  GtEq
  ArrowRight // ->
  ArrowLeft  // <-
  KwMatch
  KwOptional
  KwWhere
  KwWith
  KwUnwind
  KwReturn
  KwOrder
  KwBy
  KwAsc
  KwDesc
  KwSkip
  KwLimit
  KwDistinct
  KwAs
  KwAnd
  KwOr
  KwXor
  KwNot
  KwIn
  KwStarts
  KwEnds
  KwContains
  KwIs
  KwNull
  KwTrue
  KwFalse
  KwCreate
  KwMerge
  KwOn
  KwSet
  KwDelete
  KwDetach
  KwCall
  KwYield
  KwUnion
  KwAll
  KwCase
  KwWhen
  KwThen
  KwElse
  KwEnd
  KwShortestPath
  KwAllShortestPaths
  KwExists
  Eof
} derive(Eq)

priv struct CyToken {
  kind : CyTokKind
  line : Int
  col : Int
}

fn to_upper_ascii(s : String) -> String {
  let buf = StringBuilder(capacity=s.length())
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = s.unsafe_get(i).to_int()
    if c >= 97 && c <= 122 {
      buf.write_char((c - 32).unsafe_to_char())
    } else {
      buf.write_char(c.unsafe_to_char())
    }
    i = i + 1
  }
  buf.to_string()
}

fn is_cy_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn is_cy_alpha(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_cy_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn classify_cy_kw(s : String) -> CyTokKind {
  match to_upper_ascii(s) {
    "MATCH" => KwMatch
    "OPTIONAL" => KwOptional
    "WHERE" => KwWhere
    "WITH" => KwWith
    "UNWIND" => KwUnwind
    "RETURN" => KwReturn
    "ORDER" => KwOrder
    "BY" => KwBy
    "ASC" | "ASCENDING" => KwAsc
    "DESC" | "DESCENDING" => KwDesc
    "SKIP" => KwSkip
    "LIMIT" => KwLimit
    "DISTINCT" => KwDistinct
    "AS" => KwAs
    "AND" => KwAnd
    "OR" => KwOr
    "XOR" => KwXor
    "NOT" => KwNot
    "IN" => KwIn
    "STARTS" => KwStarts
    "ENDS" => KwEnds
    "CONTAINS" => KwContains
    "IS" => KwIs
    "NULL" => KwNull
    "TRUE" => KwTrue
    "FALSE" => KwFalse
    "CREATE" => KwCreate
    "MERGE" => KwMerge
    "ON" => KwOn
    "SET" => KwSet
    "DELETE" => KwDelete
    "DETACH" => KwDetach
    "CALL" => KwCall
    "YIELD" => KwYield
    "UNION" => KwUnion
    "ALL" => KwAll
    "CASE" => KwCase
    "WHEN" => KwWhen
    "THEN" => KwThen
    "ELSE" => KwElse
    "END" => KwEnd
    "SHORTESTPATH" => KwShortestPath
    "ALLSHORTESTPATHS" => KwAllShortestPaths
    "EXISTS" => KwExists
    _ => Ident(s)
  }
}

fn tokenize_cypher(src : String) -> Array[CyToken] {
  let len = src.length()
  let toks : Array[CyToken] = []
  let mut pos = 0
  let mut line = 1
  let mut col = 1

  while pos < len {
    let c = src.unsafe_get(pos).to_int()
    if is_cy_ws(c) {
      if c == 10 {
        line = line + 1
        col = 1
      } else {
        col = col + 1
      }
      pos = pos + 1
      continue
    }
    // Line comments // or /* ... */
    if c == 47 && pos + 1 < len {
      let c1 = src.unsafe_get(pos + 1).to_int()
      if c1 == 47 {
        pos = pos + 2
        col = col + 2
        while pos < len && src.unsafe_get(pos).to_int() != 10 {
          pos = pos + 1
          col = col + 1
        }
        continue
      }
      if c1 == 42 {
        pos = pos + 2
        col = col + 2
        while pos + 1 < len {
          if src.unsafe_get(pos).to_int() == 42 && src.unsafe_get(pos + 1).to_int() == 47 {
            pos = pos + 2
            col = col + 2
            break
          }
          if src.unsafe_get(pos).to_int() == 10 {
            line = line + 1
            col = 1
          } else {
            col = col + 1
          }
          pos = pos + 1
        }
        continue
      }
    }

    let sl = line
    let sc = col

    // Backtick-quoted identifier
    if c == 96 {
      pos = pos + 1
      col = col + 1
      let buf = StringBuilder(capacity=16)
      while pos < len {
        let ch = src.unsafe_get(pos).to_int()
        pos = pos + 1
        col = col + 1
        if ch == 96 {
          break
        }
        buf.write_char(ch.unsafe_to_char())
      }
      toks.push({ kind: Ident(buf.to_string()), line: sl, col: sc })
      continue
    }

    // Parameter $name
    if c == 36 {
      pos = pos + 1
      col = col + 1
      let buf = StringBuilder(capacity=12)
      while pos < len && (is_cy_alpha(src.unsafe_get(pos).to_int()) || is_cy_digit(src.unsafe_get(pos).to_int())) {
        buf.write_char(src.unsafe_get(pos).to_int().unsafe_to_char())
        pos = pos + 1
        col = col + 1
      }
      toks.push({ kind: Param(buf.to_string()), line: sl, col: sc })
      continue
    }

    // String literal '...' or "..."
    if c == 39 || c == 34 {
      let quote = c
      pos = pos + 1
      col = col + 1
      let buf = StringBuilder(capacity=16)
      while pos < len {
        let ch = src.unsafe_get(pos).to_int()
        pos = pos + 1
        col = col + 1
        if ch == quote {
          break
        }
        if ch == 92 && pos < len {
          let esc = src.unsafe_get(pos).to_int()
          pos = pos + 1
          col = col + 1
          buf.write_char(esc.unsafe_to_char())
        } else {
          buf.write_char(ch.unsafe_to_char())
        }
      }
      toks.push({ kind: StrLit(buf.to_string()), line: sl, col: sc })
      continue
    }

    // Identifier / Keyword
    if is_cy_alpha(c) {
      let buf = StringBuilder(capacity=16)
      while pos < len && (is_cy_alpha(src.unsafe_get(pos).to_int()) || is_cy_digit(src.unsafe_get(pos).to_int())) {
        buf.write_char(src.unsafe_get(pos).to_int().unsafe_to_char())
        pos = pos + 1
        col = col + 1
      }
      toks.push({ kind: classify_cy_kw(buf.to_string()), line: sl, col: sc })
      continue
    }

    // Numeric literal (int or float; avoid consuming '..' as decimal point)
    if is_cy_digit(c) {
      let mut iv : Int64 = 0L
      while pos < len && is_cy_digit(src.unsafe_get(pos).to_int()) {
        iv = iv * 10L + (src.unsafe_get(pos).to_int() - 48).to_int64()
        pos = pos + 1
        col = col + 1
      }
      if pos + 1 < len && src.unsafe_get(pos).to_int() == 46 && is_cy_digit(src.unsafe_get(pos + 1).to_int()) {
        pos = pos + 1
        col = col + 1
        let mut frac = 0.0
        let mut div = 1.0
        while pos < len && is_cy_digit(src.unsafe_get(pos).to_int()) {
          frac = frac * 10.0 + (src.unsafe_get(pos).to_int() - 48).to_double()
          div = div * 10.0
          pos = pos + 1
          col = col + 1
        }
        toks.push({ kind: FloatLit(iv.to_double() + frac / div), line: sl, col: sc })
      } else {
        toks.push({ kind: IntLit(iv), line: sl, col: sc })
      }
      continue
    }

    // Two-char punctuation
    let next = if pos + 1 < len { src.unsafe_get(pos + 1).to_int() } else { -1 }
    if c == 46 && next == 46 {
      toks.push({ kind: DotDot, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 45 && next == 62 {
      toks.push({ kind: ArrowRight, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 60 && next == 45 {
      toks.push({ kind: ArrowLeft, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 60 && next == 62 {
      toks.push({ kind: NotEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 33 && next == 61 {
      toks.push({ kind: NotEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 61 && next == 126 {
      toks.push({ kind: RegexEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 60 && next == 61 {
      toks.push({ kind: LtEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 62 && next == 61 {
      toks.push({ kind: GtEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else if c == 43 && next == 61 {
      toks.push({ kind: PlusEq, line: sl, col: sc })
      pos = pos + 2
      col = col + 2
    } else {
      let kind = match c {
        40 => LParen
        41 => RParen
        91 => LBracket
        93 => RBracket
        123 => LBrace
        125 => RBrace
        58 => Colon
        44 => Comma
        46 => Dot
        124 => Pipe
        43 => Plus
        45 => Minus
        42 => Star
        47 => Slash
        37 => Percent
        94 => Caret
        61 => Eq
        60 => Lt
        62 => Gt
        _ => Ident("_")
      }
      toks.push({ kind, line: sl, col: sc })
      pos = pos + 1
      col = col + 1
    }
  }
  toks.push({ kind: Eof, line, col })
  toks
}
