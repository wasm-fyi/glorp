///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Parses textual LLVM IR modules into WasmGC `Function`/`BasicBlock`/`Instruction`
/// graphs, resolves forward SSA and block references, computes RPO CFG numbering,
/// and hashes PHI/GEP/SSA structural invariants.
pub fn benchmark() -> UInt64 {
  let corpus = build_llvm_ir_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 20; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      let mod = parse_llvm_module(corpus[i])
      let st = analyze_llvm_module(mod)
      if st.ssa_defs != st.resolved_ssas {
        return 0xDEAD2001UL | i.to_uint64()
      }
      acc = mix64(acc, st.hash ^ round.to_uint64())
      acc = mix64(acc, st.funcs.to_uint64())
      acc = mix64(acc, st.decls.to_uint64())
      acc = mix64(acc, st.blocks.to_uint64())
      acc = mix64(acc, st.instrs.to_uint64())
      acc = mix64(acc, st.phi_nodes.to_uint64())
      acc = mix64(acc, st.phi_incomings.to_uint64())
      acc = mix64(acc, st.gep_nodes.to_uint64())
      acc = mix64(acc, st.gep_indices.to_uint64())
      acc = mix64(acc, st.ssa_defs.to_uint64())
      acc = mix64(acc, st.total_uses.to_uint64())
      acc = mix64(acc, st.reachable_blocks.to_uint64())
      acc = mix64(acc, st.cfg_edges.to_uint64())
    }
  }
  acc
}
