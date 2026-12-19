type
  TestEntry* = object
    row*: int32
    col*: int32
    trueVal*: float64

  SparseObs* = object
    m*: int32
    n*: int32
    nnz*: int32
    trueRank*: int32
    rowPtr*: seq[int32]
    colIdx*: seq[int32]
    obsVals*: seq[float64]
    yVals*: seq[float64]
    obsFrobNorm*: float64
    testEntries*: seq[TestEntry]

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state = state + 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc randUniform*(state: var uint64): float64 {.inline.} =
  let u = splitmix64(state) shr 11
  float64(u) * (1.0 / 9007199254740992.0)

proc randNormalApprox*(state: var uint64): float64 {.inline.} =
  # Irwin-Hall (sum of 12 uniforms - 6): exact mean 0, variance 1, deterministic
  var s = -6.0
  for _ in 0 ..< 12:
    s += randUniform(state)
  s

proc cSqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}

proc orthonormalizeCols(a: var seq[float64], rows, cols: int32) =
  for j in 0 ..< cols:
    let colJ = int(j) * int(rows)
    for p in 0 ..< j:
      let colP = int(p) * int(rows)
      var dot = 0.0
      for i in 0 ..< rows:
        dot += a[colP + int(i)] * a[colJ + int(i)]
      for i in 0 ..< rows:
        a[colJ + int(i)] -= dot * a[colP + int(i)]
    var n2 = 0.0
    for i in 0 ..< rows:
      let v = a[colJ + int(i)]
      n2 += v * v
    let invN = if n2 > 1e-24: 1.0 / cSqrt(n2) else: 0.0
    for i in 0 ..< rows:
      a[colJ + int(i)] *= invN

proc generateLowRankProblem*(
    m, n, trueRank: int32,
    samplePct: int32,
    noiseStd: float64,
    seed: uint64
): SparseObs =
  var rng = seed
  var uTrue = newSeq[float64](int(m) * int(trueRank))
  var vTrue = newSeq[float64](int(n) * int(trueRank))
  for i in 0 ..< uTrue.len:
    uTrue[i] = randNormalApprox(rng)
  for i in 0 ..< vTrue.len:
    vTrue[i] = randNormalApprox(rng)
  orthonormalizeCols(uTrue, m, trueRank)
  orthonormalizeCols(vTrue, n, trueRank)

  var sigmas = newSeq[float64](int(trueRank))
  let scale = cSqrt(float64(m) * float64(n)) * 0.45
  for r in 0 ..< trueRank:
    sigmas[r] = scale * (1.0 - 0.14 * float64(r))

  var fullM = newSeq[float64](int(m) * int(n))
  for i in 0 ..< m:
    for j in 0 ..< n:
      var val = 0.0
      for r in 0 ..< trueRank:
        val += sigmas[r] * uTrue[int(r) * int(m) + int(i)] * vTrue[int(r) * int(n) + int(j)]
      fullM[int(i) * int(n) + int(j)] = val

  var mask = newSeq[uint8](int(m) * int(n))
  var colCounts = newSeq[int32](int(n))
  let thresh = uint64(samplePct) * 100'u64

  for i in 0 ..< m:
    var rowCount = 0'i32
    for j in 0 ..< n:
      let r = splitmix64(rng) mod 10000'u64
      if r < thresh:
        mask[int(i) * int(n) + int(j)] = 1'u8
        inc rowCount
        inc colCounts[j]
    # Ensure every row has at least 2 observations
    var attempt = 0'i32
    while rowCount < 2 and attempt < n:
      let j = int32((splitmix64(rng) mod uint64(n)))
      if mask[int(i) * int(n) + int(j)] == 0'u8:
        mask[int(i) * int(n) + int(j)] = 1'u8
        inc rowCount
        inc colCounts[j]
      inc attempt

  for j in 0 ..< n:
    var attempt = 0'i32
    while colCounts[j] < 2 and attempt < m:
      let i = int32((splitmix64(rng) mod uint64(m)))
      if mask[int(i) * int(n) + int(j)] == 0'u8:
        mask[int(i) * int(n) + int(j)] = 1'u8
        inc colCounts[j]
      inc attempt

  result.m = m
  result.n = n
  result.trueRank = trueRank
  result.rowPtr = newSeq[int32](int(m) + 1)
  result.colIdx = newSeq[int32](0)
  result.obsVals = newSeq[float64](0)
  result.testEntries = newSeq[TestEntry](0)

  var frobSq = 0.0
  for i in 0 ..< m:
    result.rowPtr[i] = int32(result.colIdx.len)
    for j in 0 ..< n:
      let idx = int(i) * int(n) + int(j)
      let cleanVal = fullM[idx]
      if mask[idx] != 0'u8:
        let noisy = cleanVal + noiseStd * randNormalApprox(rng)
        result.colIdx.add(j)
        result.obsVals.add(noisy)
        frobSq += noisy * noisy
      else:
        if ((int(i) * 31 + int(j) * 17) and 3) == 0:
          result.testEntries.add(TestEntry(row: i, col: j, trueVal: cleanVal))
  result.rowPtr[m] = int32(result.colIdx.len)
  result.nnz = int32(result.colIdx.len)
  result.obsFrobNorm = cSqrt(frobSq)
  result.yVals = newSeq[float64](int(result.nnz))
