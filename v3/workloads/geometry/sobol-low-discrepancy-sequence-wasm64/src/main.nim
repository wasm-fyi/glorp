{.push checks: off.}

import sobol

var gCtx: SobolCtx

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc fnv1a64U32(h: uint64, v: uint32): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 4:
    acc = acc xor ((uint64(v) shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc verifySobolKAT(checksum: var uint64): bool =
  initSobol(gCtx, MaxSobolDims)

  # 1. Verify Antonov-Saleev incremental Gray-code matches direct Gray-code for first 512 points
  var direct: array[MaxSobolDims, uint32]
  for i in 0'u32 ..< 512'u32:
    directSobolRaw(gCtx, i, direct)
    for d in 0 ..< MaxSobolDims:
      if gCtx.x[d] != direct[d]:
        return false
    if i < 16'u32:
      for d in 0 ..< MaxSobolDims:
        checksum = fnv1a64U32(checksum, gCtx.x[d])
    nextSobolRaw(gCtx)

  # 2. Verify exact 1D Gray-code van der Corput first 8 points:
  # 0, 1/2, 3/4, 1/4, 3/8, 7/8, 5/8, 1/8 (in 0.32 fixed-point)
  const expectedDim0: array[8, uint32] = [
    0x00000000'u32, 0x80000000'u32, 0xC0000000'u32, 0x40000000'u32,
    0x60000000'u32, 0xE0000000'u32, 0xA0000000'u32, 0x20000000'u32
  ]
  resetSobol(gCtx)
  for i in 0 ..< 8:
    if gCtx.x[0] != expectedDim0[i]:
      return false
    nextSobolRaw(gCtx)

  # 3. Verify (0, 6, 2)-net stratification property across all 2^k x 2^(6-k) dyadic partitions
  # For N = 64 points in dims (0, 1), every elementary dyadic box must contain exactly 1 point.
  resetSobol(gCtx)
  var ptsX: array[64, uint32]
  var ptsY: array[64, uint32]
  for i in 0 ..< 64:
    ptsX[i] = gCtx.x[0]
    ptsY[i] = gCtx.x[1]
    nextSobolRaw(gCtx)

  var counts: array[64, uint8]
  for k in 0 .. 6:
    for c in 0 ..< 64:
      counts[c] = 0
    let shiftX = 32 - k
    let shiftY = 32 - (6 - k)
    for i in 0 ..< 64:
      let bx = if k == 0: 0'u32 else: ptsX[i] shr shiftX
      let by = if k == 6: 0'u32 else: ptsY[i] shr shiftY
      let idx = (bx shl (6 - k)) or by
      inc counts[idx]
    for c in 0 ..< 64:
      if counts[c] != 1'u8:
        return false

  true

proc runQmcIntegrals(checksum: var uint64) =
  initSobol(gCtx, MaxSobolDims)
  const NumSamples = 16384

  # Weights for Sobol-G test function (exact integral over [0,1]^16 is 1.0)
  var aCoeff: array[MaxSobolDims, float64]
  for d in 0 ..< MaxSobolDims:
    aCoeff[d] = float64(d * d + 1)

  var sumSobolG = 0.0'f64
  var sumBall4D = 0.0'f64
  var sumPoly8D = 0.0'f64
  var sumOption16D = 0.0'f64

  for i in 0 ..< NumSamples:
    var u: array[MaxSobolDims, float64]
    for d in 0 ..< MaxSobolDims:
      u[d] = float64(gCtx.x[d]) * Inv2Pow32

    # 1. 16D Sobol-G test integrand
    var prodG = 1.0'f64
    for d in 0 ..< MaxSobolDims:
      let v = 4.0'f64 * u[d] - 2.0'f64
      let absV = if v < 0.0'f64: -v else: v
      prodG *= (absV + aCoeff[d]) / (1.0'f64 + aCoeff[d])
    sumSobolG += prodG

    # 2. 4D quarter-hypersphere indicator (volume = pi^2 / 32 -> *16 = pi^2 / 2)
    let r2 = u[0]*u[0] + u[1]*u[1] + u[2]*u[2] + u[3]*u[3]
    if r2 <= 1.0'f64:
      sumBall4D += 1.0'f64

    # 3. 8D smooth polynomial integrand: prod_{d=0..7} (1 + 0.5*(u_d - 0.5)) -> exact integral = 1.0
    var prodP = 1.0'f64
    for d in 0 ..< 8:
      prodP *= (1.0'f64 + 0.5'f64 * (u[d] - 0.5'f64))
    sumPoly8D += prodP

    # 4. 16D arithmetic basket call payoff max(0, mean(u) - 0.5)
    var basket = 0.0'f64
    for d in 0 ..< MaxSobolDims:
      basket += u[d]
    basket *= (1.0'f64 / float64(MaxSobolDims))
    if basket > 0.5'f64:
      sumOption16D += (basket - 0.5'f64)

    # Fold every 256th vector's raw integer coordinates into checksum
    if (i and 255) == 255:
      for d in 0 ..< MaxSobolDims:
        checksum = fnv1a64U32(checksum, gCtx.x[d])

    nextSobolRaw(gCtx)

  let invN = 1.0'f64 / float64(NumSamples)
  let estG = sumSobolG * invN
  let estBall4D = sumBall4D * invN * 16.0'f64
  let estPoly8D = sumPoly8D * invN
  let estOpt16D = sumOption16D * invN

  # Quantize estimates to fixed-point integers for deterministic bit-exact hashing
  checksum = fnv1a64U64(checksum, cast[uint64](int64(estG * 1e9)))
  checksum = fnv1a64U64(checksum, cast[uint64](int64(estBall4D * 1e9)))
  checksum = fnv1a64U64(checksum, cast[uint64](int64(estPoly8D * 1e9)))
  checksum = fnv1a64U64(checksum, cast[uint64](int64(estOpt16D * 1e9)))

  # Sanity-check QMC convergence accuracy
  if estG < 0.99'f64 or estG > 1.01'f64:
    checksum = checksum xor 0xDEAD0002'u64
  if estBall4D < 4.90'f64 or estBall4D > 4.96'f64:
    checksum = checksum xor 0xDEAD0003'u64
  if estPoly8D < 0.999'f64 or estPoly8D > 1.001'f64:
    checksum = checksum xor 0xDEAD0004'u64

proc benchmark*(): uint64 {.exportc.} =
  var checksum = 14695981039346656037'u64
  if not verifySobolKAT(checksum):
    return 0xDEAD0001'u64
  runQmcIntegrals(checksum)
  checksum
