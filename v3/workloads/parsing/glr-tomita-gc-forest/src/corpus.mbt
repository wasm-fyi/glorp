///|
/// 1. Ambiguous Expression Grammar:
/// Terminals: 0=id, 1=+, 2=*, 3=-, 4=(, 5=), 6=EOF
/// Nonterminals: 7=E, 8=S'
pub fn make_expr_grammar() -> Grammar {
  let prods : Array[Prod] = [
    { id: 0, lhs: 8, rhs: [7] },
    { id: 1, lhs: 7, rhs: [7, 1, 7] },
    { id: 2, lhs: 7, rhs: [7, 2, 7] },
    { id: 3, lhs: 7, rhs: [7, 3, 7] },
    { id: 4, lhs: 7, rhs: [4, 7, 5] },
    { id: 5, lhs: 7, rhs: [0] },
  ]
  {
    num_terms: 7,
    num_syms: 9,
    eof_sym: 6,
    start_nt: 8,
    prods,
    sym_names: ["id", "+", "*", "-", "(", ")", "$", "E", "S'"],
  }
}

///|
/// 2. Ambiguous Dangling-Else + Block Grammar:
/// Terminals: 0=if, 1=then, 2=else, 3={, 4=}, 5=id, 6==, 7=;, 8=+, 9=EOF
/// Nonterminals: 10=S, 11=SL, 12=E, 13=S'
pub fn make_stmt_grammar() -> Grammar {
  let prods : Array[Prod] = [
    { id: 0, lhs: 13, rhs: [10] },
    { id: 1, lhs: 10, rhs: [0, 12, 1, 10] },           // if E then S
    { id: 2, lhs: 10, rhs: [0, 12, 1, 10, 2, 10] },    // if E then S else S
    { id: 3, lhs: 10, rhs: [3, 11, 4] },               // { SL }
    { id: 4, lhs: 10, rhs: [5, 6, 12, 7] },            // id = E ;
    { id: 5, lhs: 11, rhs: [10] },                     // SL -> S
    { id: 6, lhs: 11, rhs: [11, 10] },                 // SL -> SL S
    { id: 7, lhs: 12, rhs: [12, 8, 12] },              // E -> E + E
    { id: 8, lhs: 12, rhs: [5] },                      // E -> id
  ]
  {
    num_terms: 10,
    num_syms: 14,
    eof_sym: 9,
    start_nt: 13,
    prods,
    sym_names: ["if", "then", "else", "{", "}", "id", "=", ";", "+", "$", "S", "SL", "E", "S'"],
  }
}

///|
/// 3. Tomita Natural-Language PP-Attachment Grammar:
/// Terminals: 0=det, 1=n, 2=adj, 3=v, 4=p, 5=EOF
/// Nonterminals: 6=S, 7=NP, 8=N, 9=VP, 10=PP, 11=S'
pub fn make_nl_grammar() -> Grammar {
  let prods : Array[Prod] = [
    { id: 0, lhs: 11, rhs: [6] },
    { id: 1, lhs: 6, rhs: [7, 9] },     // S -> NP VP
    { id: 2, lhs: 7, rhs: [0, 8] },     // NP -> det N
    { id: 3, lhs: 7, rhs: [7, 10] },    // NP -> NP PP
    { id: 4, lhs: 7, rhs: [8] },        // NP -> N
    { id: 5, lhs: 8, rhs: [1] },        // N -> n
    { id: 6, lhs: 8, rhs: [2, 8] },     // N -> adj N
    { id: 7, lhs: 9, rhs: [3, 7] },     // VP -> v NP
    { id: 8, lhs: 9, rhs: [3] },        // VP -> v
    { id: 9, lhs: 9, rhs: [9, 10] },    // VP -> VP PP
    { id: 10, lhs: 10, rhs: [4, 7] },   // PP -> p NP
  ]
  {
    num_terms: 6,
    num_syms: 12,
    eof_sym: 5,
    start_nt: 11,
    prods,
    sym_names: ["det", "n", "adj", "v", "p", "$", "S", "NP", "N", "VP", "PP", "S'"],
  }
}

///|
pub fn lex_expr(src : String) -> Array[Token] {
  let toks : Array[Token] = []
  let mut i = 0
  let len = src.length()
  while i < len {
    let ch = src[i].to_int()
    if ch == ' ' || ch == '\n' || ch == '\t' {
      i += 1
    } else if ch == '+' {
      toks.push({ sym: 1, lex_hash: 101 })
      i += 1
    } else if ch == '*' {
      toks.push({ sym: 2, lex_hash: 102 })
      i += 1
    } else if ch == '-' {
      toks.push({ sym: 3, lex_hash: 103 })
      i += 1
    } else if ch == '(' {
      toks.push({ sym: 4, lex_hash: 104 })
      i += 1
    } else if ch == ')' {
      toks.push({ sym: 5, lex_hash: 105 })
      i += 1
    } else {
      let mut h = 0x811C9DC5U.reinterpret_as_int()
      while i < len {
        let c = src[i].to_int()
        if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' {
          h = (h ^ c) * 16777619
          i += 1
        } else {
          break
        }
      }
      toks.push({ sym: 0, lex_hash: h })
    }
  }
  toks.push({ sym: 6, lex_hash: 0 })
  toks
}

///|
pub fn lex_words(src : String, map : Array[(String, Int)], fallback_sym : Int, eof_sym : Int) -> Array[Token] {
  let toks : Array[Token] = []
  let mut i = 0
  let len = src.length()
  while i < len {
    let ch = src[i].to_int()
    if ch == ' ' || ch == '\n' || ch == '\t' {
      i += 1
    } else if ch == '{' || ch == '}' || ch == '=' || ch == ';' || ch == '+' {
      let s = src[i:i + 1].to_string()
      let mut found = fallback_sym
      for pair in map {
        if pair.0 == s {
          found = pair.1
          break
        }
      }
      toks.push({ sym: found, lex_hash: ch * 31 })
      i += 1
    } else {
      let start = i
      let mut h = 0x811C9DC5U.reinterpret_as_int()
      while i < len {
        let c = src[i].to_int()
        if c == ' ' || c == '\n' || c == '\t' || c == '{' || c == '}' || c == '=' || c == ';' || c == '+' {
          break
        }
        h = (h ^ c) * 16777619
        i += 1
      }
      let word = src[start:i].to_string()
      let mut found = fallback_sym
      for pair in map {
        if pair.0 == word {
          found = pair.1
          break
        }
      }
      toks.push({ sym: found, lex_hash: h })
    }
  }
  toks.push({ sym: eof_sym, lex_hash: 0 })
  toks
}
