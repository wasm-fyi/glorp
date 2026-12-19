///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let expr_tbl = build_glr_table(make_expr_grammar())
  let stmt_tbl = build_glr_table(make_stmt_grammar())
  let nl_tbl = build_glr_table(make_nl_grammar())

  let mut acc = 14695981039346656037UL
  acc = bench_mix(acc, expr_tbl.num_states.to_uint64())
  acc = bench_mix(acc, stmt_tbl.num_states.to_uint64())
  acc = bench_mix(acc, nl_tbl.num_states.to_uint64())

  // 1. Ambiguous expressions verifying exact Catalan numbers C_n = 1, 2, 5, 14, 42, 132
  let expr_cases : Array[(String, UInt64)] = [
    ("a + b", 1UL),
    ("a + b * c", 2UL),
    ("a + b * c - d", 5UL),
    ("a + b * c - d + e", 14UL),
    ("a + b * c - d + e * f", 42UL),
    ("a + b * c - d + e * f - g", 132UL),
    ("(a + b * c) * (d - e + f)", 4UL),
  ]

  for round = 0; round < 3; round = round + 1 {
    for tc in expr_cases {
      let (src, exp_trees) = tc
      let toks = lex_expr(src)
      let res = glr_parse(expr_tbl, toks)
      if !res.accepted || res.tree_count != exp_trees {
        return 0xDEAD1000UL | res.tree_count
      }
      acc = bench_mix(acc, res.forest_hash)
      acc = bench_mix(acc, res.gss_merges.to_uint64())
      acc = bench_mix(acc, res.sppf_nodes.to_uint64())
    }

    // Reject malformed expression
    let bad_expr = glr_parse(expr_tbl, lex_expr("a + * b )"))
    if bad_expr.accepted {
      return 0xDEAD10FFUL
    }
    acc = bench_mix(acc, bad_expr.gss_nodes.to_uint64())

    // 2. Ambiguous dangling-else + block statements
    let stmt_map = [
      ("if", 0), ("then", 1), ("else", 2), ("{", 3), ("}", 4),
      ("=", 6), (";", 7), ("+", 8),
    ]
    let stmt_cases = [
      "if x then if y then z = a ; else z = b ;",
      "if a + b then if c then { x = y + z ; w = x ; } else x = a + b + c ;",
      "{ if x then if y then if z then a = b ; else a = c ; else a = d ; }",
    ]
    for idx = 0; idx < stmt_cases.length(); idx = idx + 1 {
      let s = stmt_cases[idx]
      let toks = lex_words(s, stmt_map, 5, 9)
      let res = glr_parse(stmt_tbl, toks)
      if !res.accepted || res.tree_count < 2UL {
        return 0xDEAD2000UL | (res.tree_count << 8) | idx.to_uint64()
      }
      acc = bench_mix(acc, res.tree_count)
      acc = bench_mix(acc, res.forest_hash)
      acc = bench_mix(acc, res.gss_links.to_uint64())
    }

    // 3. Tomita PP-attachment natural-language sentences
    let nl_map = [
      ("the", 0), ("a", 0), ("man", 1), ("telescope", 1), ("park", 1),
      ("bird", 1), ("branch", 1), ("big", 2), ("old", 2), ("saw", 3),
      ("watched", 3), ("with", 4), ("in", 4), ("on", 4),
    ]
    let nl_cases : Array[(String, UInt64)] = [
      ("the man saw the bird with the telescope", 2UL),
      ("the big man watched the bird with the telescope in the park", 5UL),
      ("the old man saw a big bird with a telescope in the park on a branch", 14UL),
    ]
    for tc in nl_cases {
      let (s, exp_trees) = tc
      let toks = lex_words(s, nl_map, 1, 5)
      let res = glr_parse(nl_tbl, toks)
      if !res.accepted || res.tree_count != exp_trees {
        return 0xDEAD3000UL | res.tree_count
      }
      acc = bench_mix(acc, res.forest_hash)
      acc = bench_mix(acc, res.gss_merges.to_uint64())
    }
  }

  acc
}
