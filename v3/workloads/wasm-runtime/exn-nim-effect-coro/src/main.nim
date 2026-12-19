import effects

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # Suite 1: Tail-resumptive Generator Coroutine with Yield/Raise/Abort
  var genEnv: GenPipelineEnv
  for round in 0 ..< 4:
    zeroMem(addr genEnv, sizeof(genEnv))
    genEnv.curVal = 27 + int32(round * 19)
    genEnv.limit = 40 + int32(round * 15)
    genEnv.fibA = 1
    genEnv.fibB = 1
    genEnv.primeCand = 2 + int32(round * 11)
    let h = eff_run_coro(generatorCoroStep, addr genEnv, 0, 1200)
    digest = mix64(digest, h)
    digest = mix64(digest, uint64(genEnv.hdr.yieldCount))
    digest = mix64(digest, uint64(genEnv.hdr.raiseCount))
    digest = mix64(digest, uint64(genEnv.hdr.abortCount))
    digest = mix64(digest, cast[uint64](genEnv.sum))

  # Suite 2: Delimited try_table Backtracking Effect Handler for 8-Queens
  var qEnv: BacktrackEnv
  zeroMem(addr qEnv, sizeof(qEnv))
  qEnv.n = 8
  qEnv.solHash = 0xcbf29ce484222325'u64
  let qRes = eff_try_probe(queensProbe, addr qEnv, 0)
  if qEnv.solutions != 92:
    return 0xDEAD0001'u64
  digest = mix64(digest, qRes)
  digest = mix64(digest, uint64(qEnv.solutions))
  digest = mix64(digest, uint64(qEnv.pruned))
  digest = mix64(digest, uint64(qEnv.hdr.raiseCount))
  digest = mix64(digest, qEnv.solHash)

  # Suite 3: Stateful Transducer Coroutine + xxHash verification
  var trEnv: TransducerEnv
  zeroMem(addr trEnv, sizeof(trEnv))
  var seed = 0x9e3779b97f4a7c15'u64
  for i in 0 ..< 64:
    seed = (seed xor (seed shl 13)) * 0xbf58476d1ce4e5b9'u64
    trEnv.ring[i] = int32(seed and 0xffff'u64)
  trEnv.state = 1337
  let th = eff_run_coro(transducerStep, addr trEnv, 0, 600)
  let rh = XXH64(addr trEnv.ring[0], csize_t(sizeof(trEnv.ring)), th)
  digest = mix64(digest, th)
  digest = mix64(digest, rh)
  digest = mix64(digest, cast[uint64](trEnv.accum))
  digest = mix64(digest, uint64(trEnv.hdr.yieldCount))
  digest = mix64(digest, uint64(trEnv.hdr.raiseCount))

  return digest
