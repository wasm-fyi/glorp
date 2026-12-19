import linalg
import objectives
import cmaes

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quant(x: float64): uint64 {.inline.} =
  let clamped = if x > 1e9: 1e9 elif x < -1e9: -1e9 else: x
  let s = clamped * 10000.0
  uint64(int64(if s >= 0.0: s + 0.5 else: s - 0.5))

proc runSuite(): uint64 =
  var h = 14695981039346656037'u64

  var p1 = makeProblem(1, lkRotatedEllipsoid, 14, 180, 1.5, 0xC4A3_0001'u64)
  var p2 = makeProblem(2, lkRosenbrock, 12, 220, 0.8, 0xC4A3_0002'u64)
  var p3 = makeProblem(3, lkRotatedDiscus, 14, 160, 1.5, 0xC4A3_0003'u64)
  var p4 = makeProblem(4, lkAckley, 12, 160, 1.8, 0xC4A3_0004'u64)
  var p5 = makeProblem(5, lkRastrigin, 10, 180, 1.6, 0xC4A3_0005'u64)

  let r1 = runCmaEs(p1, 14, 0xAA01_1111'u64)
  let r2 = runCmaEs(p2, 14, 0xAA02_2222'u64)
  let r3 = runCmaEs(p3, 14, 0xAA03_3333'u64)
  let r4 = runCmaEs(p4, 24, 0xAA04_4444'u64)
  let r5 = runCmaEs(p5, 32, 0xAA05_5555'u64)

  let results = [r1, r2, r3, r4, r5]
  for idx in 0 ..< results.len:
    let r = results[idx]
    # Verify real optimization progress
    if r.bestFitness >= r.initFitness * 0.25:
      return 0xDEAD_0000_0000_0000'u64 or uint64(idx + 1)
    h = fnv1a64(h, uint64(idx + 1))
    h = fnv1a64(h, uint64(r.evals))
    h = fnv1a64(h, uint64(r.eigenSweeps))
    h = fnv1a64(h, quant(r.bestFitness))
    h = fnv1a64(h, quant(r.finalSigma * 100.0))
    h = fnv1a64(h, quant(c_log(r.condNumber + 1.0)))
    for xi in 0 ..< r.bestX.len:
      h = fnv1a64(h, quant(r.bestX[xi]))
  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  runSuite()
