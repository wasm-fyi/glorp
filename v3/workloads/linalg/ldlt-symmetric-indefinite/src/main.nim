import std/math
import ldlt

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc ldltXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "ldlt_xxh64", cdecl.}
proc ldltTrap() {.importc: "ldlt_trap", cdecl, noreturn.}

proc splitmix64(state: var uint64): uint64 =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc mix64(h: uint64, x: uint64): uint64 =
  var z = h xor x
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc roundToI64(v: float64): int64 =
  if v >= 0.0: int64(v + 0.5) else: int64(v - 0.5)

proc quantizeF64(v: float64, scale: float64): uint64 =
  cast[uint64](roundToI64(v * scale))

proc buildKktSystem(pDim, mDim: int, reg: float64, seedInit: uint64): (seq[float64], seq[float64]) =
  let n = pDim + mDim
  var kMat = newSeq[float64](n * n)
  var bVec = newSeq[float64](n)
  var rng = seedInit

  # Build SPD Hessian H = B^T * B + diag(1.5)
  var bMat = newSeq[float64](pDim * pDim)
  for i in 0 ..< pDim:
    for j in 0 ..< pDim:
      let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      bMat[i * pDim + j] = r * 0.45

  for i in 0 ..< pDim:
    for j in i ..< pDim:
      var s = 0.0
      for t in 0 ..< pDim:
        s += bMat[t * pDim + i] * bMat[t * pDim + j]
      if i == j:
        s += 2.2 + 0.1 * float64(i mod 5)
      kMat[i * n + j] = s
      kMat[j * n + i] = s

  # Build full-rank constraint block A (mDim x pDim) with diagonal boost on first mDim cols
  for i in 0 ..< mDim:
    for j in 0 ..< pDim:
      let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      var val = r * 0.8
      if i == j:
        val += 1.75
      kMat[(pDim + i) * n + j] = val
      kMat[j * n + (pDim + i)] = val

  # Lower-right regularization block (-reg * I): when reg == 0.0, forces 2x2 block pivots!
  for i in 0 ..< mDim:
    kMat[(pDim + i) * n + (pDim + i)] = -reg

  for i in 0 ..< n:
    let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
    bVec[i] = 1.0 + r * 1.6

  (kMat, bVec)

proc buildSymmetricIndefiniteHankel(n: int, seedInit: uint64): (seq[float64], seq[float64]) =
  var kMat = newSeq[float64](n * n)
  var bVec = newSeq[float64](n)
  var rng = seedInit

  for i in 0 ..< n:
    for j in i ..< n:
      let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      # Near-zero alternating diagonal to exercise both 1x1 and 2x2 Bunch-Kaufman pivots
      let val = if i == j: (if (i and 1) == 0: 0.02 * r else: -0.02 * r)
                else: 0.65 * cos(0.37 * float64(i + j + 1)) + 0.35 * r
      kMat[i * n + j] = val
      kMat[j * n + i] = val
    bVec[i] = sin(0.41 * float64(i + 1)) + 0.5

  (kMat, bVec)

proc buildMultiplierFirstKkt(mDim, pDim: int, seedInit: uint64): (seq[float64], seq[float64]) =
  ## Builds saddle-point KKT matrix [0, A; A^T, H] where the leading mDim x mDim
  ## diagonal block is identically zero, forcing 2x2 Bunch-Kaufman block pivots.
  let n = mDim + pDim
  var kMat = newSeq[float64](n * n)
  var bVec = newSeq[float64](n)
  var rng = seedInit

  var bMat = newSeq[float64](pDim * pDim)
  for i in 0 ..< pDim:
    for j in 0 ..< pDim:
      let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      bMat[i * pDim + j] = r * 0.45

  for i in 0 ..< pDim:
    for j in i ..< pDim:
      var s = 0.0
      for t in 0 ..< pDim:
        s += bMat[t * pDim + i] * bMat[t * pDim + j]
      if i == j:
        s += 0.35 + 0.05 * float64(i mod 5)
      kMat[(mDim + i) * n + (mDim + j)] = s
      kMat[(mDim + j) * n + (mDim + i)] = s

  for i in 0 ..< mDim:
    for j in 0 ..< pDim:
      let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      var val = r * 0.8
      if i == j:
        val += 3.5
      kMat[i * n + (mDim + j)] = val
      kMat[(mDim + j) * n + i] = val

  for i in 0 ..< n:
    let r = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
    bVec[i] = 1.0 + r * 1.6

  (kMat, bVec)

proc runWorkload(): uint64 =
  var h = 0xCBF29CE484222325'u64

  # Case 1: Multiplier-first KKT system [0, A; A^T, H] (m=20, p=36) -> forces 2x2 pivots, inertia (36, 20, 0)
  let (k1, b1) = buildMultiplierFirstKkt(20, 36, 0x1122334455667788'u64)
  let fac1 = bunchKaufmanLdlt(k1, 56)
  if fac1.pivots2x2 == 0 or fac1.posInertia != 36 or fac1.negInertia != 20 or fac1.zeroInertia != 0:
    ldltTrap()
  let x1 = solveLdlt(fac1, b1)
  let res1 = relativeResidual(k1, x1, b1, 56)
  if not (res1 < 1e-10):
    ldltTrap()
  h = mix64(h, uint64(fac1.pivots1x1))
  h = mix64(h, uint64(fac1.pivots2x2))
  h = mix64(h, quantizeF64(res1, 1e13))

  var qx1 = newSeq[int64](56)
  for i in 0 ..< 56:
    qx1[i] = roundToI64(x1[i] * 1e7)
  h = mix64(h, ldltXxh64(addr qx1[0], csize_t(56 * sizeof(int64)), 0x101'u64))

  # Case 2: Larger regularized KKT system (p=52, m=28, reg=1e-4)
  let (k2, b2) = buildKktSystem(52, 28, 1e-4, 0x99AABBCCDDEEFF00'u64)
  let fac2 = bunchKaufmanLdlt(k2, 80)
  if fac2.posInertia != 52 or fac2.negInertia != 28:
    ldltTrap()
  let x2 = solveLdlt(fac2, b2)
  let res2 = relativeResidual(k2, x2, b2, 80)
  if not (res2 < 1e-10):
    ldltTrap()
  h = mix64(h, uint64(fac2.pivots1x1))
  h = mix64(h, uint64(fac2.pivots2x2))
  var qx2 = newSeq[int64](80)
  for i in 0 ..< 80:
    qx2[i] = roundToI64(x2[i] * 1e7)
  h = mix64(h, ldltXxh64(addr qx2[0], csize_t(80 * sizeof(int64)), 0x202'u64))

  # Case 3: Dense symmetric indefinite Hankel-like matrix (n=48) with near-zero diagonal
  let (k3, b3) = buildSymmetricIndefiniteHankel(48, 0xCAFEBABE12345678'u64)
  let fac3 = bunchKaufmanLdlt(k3, 48)
  if fac3.pivots2x2 == 0:
    ldltTrap()
  let x3 = solveLdlt(fac3, b3)
  let res3 = relativeResidual(k3, x3, b3, 48)
  if not (res3 < 1e-10):
    ldltTrap()
  h = mix64(h, uint64(fac3.posInertia))
  h = mix64(h, uint64(fac3.negInertia))
  var qx3 = newSeq[int64](48)
  for i in 0 ..< 48:
    qx3[i] = roundToI64(x3[i] * 1e7)
  h = mix64(h, ldltXxh64(addr qx3[0], csize_t(48 * sizeof(int64)), 0x303'u64))

  h

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
