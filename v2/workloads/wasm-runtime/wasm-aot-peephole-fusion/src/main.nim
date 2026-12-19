import wasm_ir, peephole_passes, corpus

proc glorp_heap_reset() {.importc.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc.}

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let funcs = buildKernelCorpus()
  var acc = 0x517CC1B727220A95'u64

  for rep in 0 ..< 16:
    for idx, raw in funcs:
      var g = decodeFuncToIr(raw, 4)
      let stats = runPeepholePipeline(g)
      let optBytes = encodeIrToWasm(g)

      # Re-decode optimized Wasm 2.0 bytecode to verify roundtrip structural integrity
      let g2 = decodeFuncToIr(optBytes, 4)
      if g2.roots.len != g.roots.len:
        return 0xDEAD0001'u64

      let h = XXH64(unsafeAddr optBytes[0], csize_t(optBytes.len), 0x9E3779B97F4A7C15'u64 xor uint64(idx + rep * 7))
      acc = (acc xor h) * 1099511628211'u64
      acc = (acc xor uint64(stats.fusedLoads * 131 + stats.fusedSplats * 17 + stats.foldedShuffles * 31 + stats.foldedSignExts * 7 + stats.dceEliminated)) * 1099511628211'u64
      acc = (acc xor uint64(raw.len - optBytes.len)) * 1099511628211'u64

  acc
