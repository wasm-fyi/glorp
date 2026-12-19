import sparse_obs, svd_core, svt_solver

proc glorp_heap_reset() {.importc.}

proc mix64(h, v: uint64): uint64 {.inline.} =
  var x = (h xor v) * 0x9E3779B97F4A7C15'u64
  x = (x xor (x shr 30)) * 0xBF58476D1CE4E5B9'u64
  x xor (x shr 31)

proc quantHash(h: uint64, val, scale: float64): uint64 {.inline.} =
  let clean = if val == 0.0: 0.0 else: val
  var scaled = clean * scale
  if scaled > 9.0e15: scaled = 9.0e15
  if scaled < -9.0e15: scaled = -9.0e15
  let q = int64(scaled + (if scaled >= 0.0: 0.5 else: -0.5))
  mix64(h, cast[uint64](q))

proc selfCheckLanczosVsJacobi(): bool =
  # Verify Lanczos top-4 SVD agrees closely with full dense Jacobi SVD on a 20x16 matrix
  var rng = 0x5356545F43484B31'u64
  const m = 20'i32
  const n = 16'i32
  var dense = newSeq[float64](int(m * n))
  var obs: SparseObs
  obs.m = m
  obs.n = n
  obs.rowPtr = newSeq[int32](int(m) + 1)
  obs.colIdx = newSeq[int32](int(m * n))
  obs.yVals = newSeq[float64](int(m * n))
  for i in 0 ..< m:
    obs.rowPtr[i] = i * n
    for j in 0 ..< n:
      let val = randNormalApprox(rng)
      let idx = int(i * n + j)
      obs.colIdx[idx] = j
      obs.yVals[idx] = val
      dense[int(j * m + i)] = val
  obs.rowPtr[m] = m * n
  obs.nnz = m * n

  var uJ, sJ, vJ: seq[float64]
  jacobiSvdDense(dense, m, n, uJ, sJ, vJ, 20)

  var uL, sL, vL: seq[float64]
  lanczosTopKSvd(obs, 4'i32, 16'i32, uL, sL, vL)

  for k in 0 ..< 4:
    if cFabs(sJ[k] - sL[k]) > 1e-8:
      return false
  true

proc runWorkload(): uint64 =
  if not selfCheckLanczosVsJacobi():
    return 0xDEAD0001'u64

  var acc = 0xCBF29CE484222325'u64

  # Problem 1: 48x40 rank-3 noiseless rating matrix, 45% observed
  var p1 = generateLowRankProblem(48, 40, 3, 45, 0.0, 0x1122334455667788'u64)
  let r1 = solveSvt(p1, 2.5, 45, 1e-3, 10)
  if r1.relObsErr > 0.05 or r1.testRmse > 1.5:
    return 0xDEAD0101'u64
  acc = mix64(acc, uint64(r1.iters))
  acc = mix64(acc, uint64(r1.finalRank))
  acc = quantHash(acc, r1.relObsErr, 1e6)
  acc = quantHash(acc, r1.testRmse, 1e6)
  acc = quantHash(acc, r1.nuclearNorm, 1e4)
  for t in 0 ..< int(r1.finalRank):
    acc = quantHash(acc, r1.sFact[t], 1e5)

  # Problem 2: 64x48 rank-4 collaborative filtering matrix, 42% observed, light noise
  var p2 = generateLowRankProblem(64, 48, 4, 42, 0.015, 0x99AABBCCDDEEFF01'u64)
  let r2 = solveSvt(p2, 2.4, 40, 2e-3, 12)
  if r2.relObsErr > 0.06 or r2.testRmse > 2.0:
    return 0xDEAD0201'u64
  acc = mix64(acc, uint64(r2.iters))
  acc = mix64(acc, uint64(r2.finalRank))
  acc = quantHash(acc, r2.relObsErr, 1e6)
  acc = quantHash(acc, r2.testRmse, 1e6)
  acc = quantHash(acc, r2.nuclearNorm, 1e4)
  for t in 0 ..< int(r2.finalRank):
    acc = quantHash(acc, r2.sFact[t], 1e5)

  # Problem 3: 56x56 rank-5 symmetric-scale sensor matrix, 50% observed
  var p3 = generateLowRankProblem(56, 56, 5, 50, 0.01, 0x0F1E2D3C4B5A6978'u64)
  let r3 = solveSvt(p3, 2.3, 40, 2e-3, 14)
  if r3.relObsErr > 0.06 or r3.testRmse > 2.0:
    return 0xDEAD0301'u64
  acc = mix64(acc, uint64(r3.iters))
  acc = mix64(acc, uint64(r3.finalRank))
  acc = quantHash(acc, r3.relObsErr, 1e6)
  acc = quantHash(acc, r3.testRmse, 1e6)
  acc = quantHash(acc, r3.nuclearNorm, 1e4)
  for t in 0 ..< int(r3.finalRank):
    acc = quantHash(acc, r3.sFact[t], 1e5)

  acc

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runWorkload()
