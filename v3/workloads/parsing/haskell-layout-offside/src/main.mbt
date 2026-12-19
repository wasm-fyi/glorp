///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let corpus = build_haskell_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 10; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      let out = parse_haskell_module(corpus[i])
      if out.error_count != 0 || out.hs_mod.decls.length() == 0 {
        return 0xDEAD0000UL | (i.to_uint64() << 8) | out.error_count.to_uint64()
      }
      if out.vopen_count != out.vclose_count {
        return 0xDEAD9000UL | (out.vopen_count.to_uint64() << 8) | out.vclose_count.to_uint64()
      }
      acc = bench_mix(acc, out.ast_hash)
      acc = bench_mix(acc, out.vopen_count.to_uint64())
      acc = bench_mix(acc, out.vsemi_count.to_uint64())
      acc = bench_mix(acc, out.max_layout_depth.to_uint64())
      acc = bench_mix(acc, out.expr_nodes.to_uint64())
      acc = bench_mix(acc, out.pat_nodes.to_uint64())
      acc = bench_mix(acc, out.hs_mod.decls.length().to_uint64())
    }
  }

  acc
}
