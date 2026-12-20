///|
pub fn benchmark() -> UInt64 {
  let corpus = build_solidity_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 16; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      let tc = corpus[i]
      let mut got_err = 0
      let mut diag = 0
      try {
        let toks = lex_solidity(tc.src)
        let parser = SolParser::new(toks)
        let unit = parser.parse_source_unit()
        let stats = analyze_source_unit(unit)
        acc = fnv_mix(acc, stats.ast_hash)
        acc = fnv_mix(acc, stats.contracts.to_uint64())
        acc = fnv_mix(acc, stats.state_slots.to_uint64())
        acc = fnv_mix(acc, stats.mappings.to_uint64())
        acc = fnv_mix(acc, stats.payable_fns.to_uint64())
        acc = fnv_mix(acc, stats.assembly_blocks.to_uint64())
        acc = fnv_mix(acc, stats.selectors.to_uint64())
      } catch {
        SolLexError(_, l, c) => {
          got_err = 1
          diag = l * 1000 + c
        }
        SolParseError(_, l, c) => {
          got_err = 2
          diag = l * 1000 + c
        }
        SolSemanticError(_, l) => {
          got_err = 3
          diag = l * 1000
        }
      }
      if got_err != tc.expect_err {
        return 0xDEAD00000000UL | (i.to_uint64() << 16) | (got_err.to_uint64() << 8) | (diag % 256).to_uint64()
      }
      acc = fnv_mix(acc, (got_err * 100000 + diag).to_uint64())
    }
  }
  acc
}
