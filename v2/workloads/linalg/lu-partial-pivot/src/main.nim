import std/math
import doolittle_lu

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc makeRhsFromExact(a: openArray[float64], xTrue: openArray[float64], n: int): seq[float64] =
  result = newSeq[float64](n)
  for i in 0 ..< n:
    var sum = 0.0
    let ri = i * n
    for j in 0 ..< n:
      sum += a[ri + j] * xTrue[j]
    result[i] = sum

proc buildPivotHeavySmall8(): seq[float64] =
  let n = 8
  result = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in 0 ..< n:
      # Anti-diagonal dominant + asymmetric fill forcing partial row pivoting
      let shiftCol = (n - 1 - i)
      var v = 0.15 * sin(float64(i * 3 + j * 5 + 1))
      if j == shiftCol:
        v += 4.5 + 0.3 * float64(i)
      elif j == (i + 2) mod n:
        v -= 1.2
      result[i * n + j] = v

proc buildDenseToeplitzTrig64(): seq[float64] =
  let n = 64
  result = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in 0 ..< n:
      let d = abs(i - j)
      var v = 0.45 * cos(0.23 * float64(i - j)) / (1.0 + 0.35 * float64(d))
      if i > j:
        v += 0.12 * sin(0.17 * float64(i + 2 * j))
      if i == j:
        v += 3.8 + 0.04 * float64(i)
      result[i * n + j] = v

proc buildSaddlePivot64(): seq[float64] =
  let n = 64
  result = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in 0 ..< n:
      # Zeroes on main diagonal for even rows -> requires row swapping on every even column
      let partner = if (i and 1) == 0: i + 1 else: i - 1
      var v = 0.08 * sin(0.31 * float64(i + 1) * float64(j + 1)) / (1.0 + 0.2 * float64(abs(i - j)))
      if j == partner:
        v += 3.2 * (if (i and 1) == 0: 1.0 else: -1.0)
      elif (i and 1) == 1 and j == i:
        v += 1.4
      result[i * n + j] = v

proc buildCauchyReg64(): seq[float64] =
  let n = 64
  result = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in 0 ..< n:
      let xi = 0.5 + float64(i) * 0.25
      let yj = 0.45 + float64(j) * 0.25
      var v = 1.0 / (xi + yj)
      if i == j:
        v += 0.02
      result[i * n + j] = v

proc solveAndCheck(
  a: openArray[float64],
  n: int,
  numRhs: int,
  doRefine: bool,
  maxTol: float64,
  h: var uint64,
  tag: uint64
): uint64 =
  let fac = factorDoolittleLU(a, n)
  if fac.singular:
    return 0xDEAD0000'u64 or tag

  h = fnv1a64(h, uint64(n))
  h = fnv1a64(h, uint64(fac.pivSwaps))
  for i in 0 ..< n:
    h = fnv1a64(h, uint64(fac.piv[i]))

  var xTrue = newSeq[float64](n)
  for rhsIdx in 0 ..< numRhs:
    for j in 0 ..< n:
      xTrue[j] = 0.6 * cos(0.19 * float64(j + 1 + rhsIdx * 7)) + 0.4 * float64(((j + rhsIdx * 5) mod 11) - 5) / 5.0
    let b = makeRhsFromExact(a, xTrue, n)
    var x = solveDoolittleLU(fac, b)
    if doRefine:
      refineOnce(a, fac, b, x)

    let resInf = maxResidualInf(a, b, x, n)
    if resInf > maxTol:
      return 0xDEAD1000'u64 or (tag shl 8) or uint64(rhsIdx)

    var errTrue = 0.0
    for j in 0 ..< n:
      let d = abs(x[j] - xTrue[j])
      if d > errTrue: errTrue = d
      h = fnv1a64(h, quantizeF64(x[j], 1.0e8))
    if errTrue > maxTol * 1.0e4:
      return 0xDEAD2000'u64 or (tag shl 8) or uint64(rhsIdx)

  0'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Known-answer test: 8x8 anti-diagonal permutation-heavy matrix
  let aKat = buildPivotHeavySmall8()
  var err = solveAndCheck(aKat, 8, 2, false, 1.0e-12, h, 1'u64)
  if err != 0'u64: return err

  # 2. Dense 64x64 nonsymmetric Toeplitz+trig system with 4 cached-LU RHS solves
  let aToep = buildDenseToeplitzTrig64()
  err = solveAndCheck(aToep, 64, 4, false, 1.0e-10, h, 2'u64)
  if err != 0'u64: return err

  # 3. Dense 64x64 zero-diagonal saddle system forcing heavy partial pivoting
  let aSaddle = buildSaddlePivot64()
  err = solveAndCheck(aSaddle, 64, 3, true, 1.0e-10, h, 3'u64)
  if err != 0'u64: return err

  # 4. Dense 64x64 regularized Cauchy system + iterative refinement
  let aCauchy = buildCauchyReg64()
  err = solveAndCheck(aCauchy, 64, 2, true, 1.0e-9, h, 4'u64)
  if err != 0'u64: return err

  h
