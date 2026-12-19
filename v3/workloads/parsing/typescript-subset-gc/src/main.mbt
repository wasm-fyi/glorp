///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Parses & semantically analyzes the full TypeScript-subset corpus (interfaces,
/// union/intersection/conditional/generic types, classes, async/await functions,
/// arrow functions, and error-recovery cases) across 12 rounds into typed WasmGC
/// AST structs, verifying exact exception classes & AST counts.
pub fn benchmark() -> UInt64 {
  let corpus = build_ts_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 12; round = round + 1 {
    let mut ok_count = 0
    let mut err_count = 0
    for i = 0; i < corpus.length(); i = i + 1 {
      let tc = corpus[i]
      // Add deterministic round comment prefix to prevent cross-round aliasing
      let src = "// round " + round.to_string() + "\n" + tc.src
      let mut got_err = 0
      let mut err_code = 0
      try {
        let prog = parse_typescript(src)
        let stats = analyze_program(prog)
        ok_count += 1
        acc = bench_mix(acc, stats.ast_hash)
        acc = bench_mix(acc, stats.interfaces.to_uint64())
        acc = bench_mix(acc, stats.type_aliases.to_uint64())
        acc = bench_mix(acc, stats.unions.to_uint64())
        acc = bench_mix(acc, stats.intersections.to_uint64())
        acc = bench_mix(acc, stats.generics.to_uint64())
        acc = bench_mix(acc, stats.arrow_fns.to_uint64())
        acc = bench_mix(acc, stats.async_fns.to_uint64())
        acc = bench_mix(acc, stats.await_points.to_uint64())
        acc = bench_mix(acc, stats.resolved_props.to_uint64())
        acc = bench_mix(acc, stats.instantiated_types.to_uint64())
      } catch {
        LexError(_, line, col) => {
          got_err = 1
          err_code = line * 1000 + col
          err_count += 1
        }
        ParseError(_, line, col) => {
          got_err = 2
          err_code = line * 1000 + col
          err_count += 1
        }
        TypeCheckError(_, code) => {
          got_err = 3
          err_code = code
          err_count += 1
        }
      }
      if got_err != tc.expect_err {
        return 0xDEAD0000UL | (i.to_uint64() << 8) | got_err.to_uint64()
      }
      acc = bench_mix(acc, got_err.to_uint64())
      acc = bench_mix(acc, err_code.to_uint64())
    }
    if ok_count != 4 || err_count != 4 {
      return 0xDEADFFFFUL
    }
    acc = bench_mix(acc, ok_count.to_uint64())
    acc = bench_mix(acc, err_count.to_uint64())
  }

  acc
}
