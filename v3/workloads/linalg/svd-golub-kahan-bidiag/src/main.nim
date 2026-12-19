import std/math
import gk_svd

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc gkXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "gk_xxh64", cdecl.}
proc gkTrap() {.importc: "gk_trap", cdecl, noreturn.}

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

proc buildDenseMatrix(m, n: int, decay: float64, rankCap: int, seedInit: uint64): seq[float64] =
  var rng = seedInit
  var mat = newSeq[float64](m * n)
  let r = min(m, n)
  let activeRank = min(r, rankCap)

  # Generate planted rank-controlled dense matrix with trigonometric + PRNG mix
  var uBasis = newSeq[float64](m * activeRank)
  var vBasis = newSeq[float64](n * activeRank)
  for k in 0 ..< activeRank:
    for i in 0 ..< m:
      let r1 = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      uBasis[k * m + i] = sin(0.27 * float64((i + 1) * (k + 1))) + 0.45 * r1
    for j in 0 ..< n:
      let r2 = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      vBasis[k * n + j] = cos(0.31 * float64((j + 1) * (k + 2))) + 0.45 * r2

  for k in 0 ..< activeRank:
    let sigma = exp(-decay * float64(k) / float64(max(1, activeRank - 1)))
    for i in 0 ..< m:
      let uk = sigma * uBasis[k * m + i]
      for j in 0 ..< n:
        mat[i * n + j] += uk * vBasis[k * n + j]
  mat

proc buildClusteredMatrix(m, n: int, seedInit: uint64): seq[float64] =
  var rng = seedInit
  var mat = newSeq[float64](m * n)
  for i in 0 ..< m:
    for j in 0 ..< n:
      let u = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
      let hankel = 1.0 / float64(i + j + 2)
      let osc = 0.35 * sin(0.43 * float64(i + 1) - 0.29 * float64(j + 1))
      mat[i * n + j] = hankel + osc + 0.25 * u
  mat

proc foldCase(hIn: uint64, a: seq[float64], m, n: int, seed: uint64): uint64 =
  let res = golubKahanSvd(a, m, n)
  let (relErr, orthoU, orthoV) = verifySvdResiduals(a, res)
  if not (relErr < 1e-10 and orthoU < 1e-10 and orthoV < 1e-10):
    gkTrap()
  # Verify monotonic non-increasing singular values
  for i in 0 ..< (res.r - 1):
    if res.s[i] + 1e-12 < res.s[i + 1]:
      gkTrap()

  var qs = newSeq[int64](res.r)
  for i in 0 ..< res.r:
    qs[i] = roundToI64(res.s[i] * 1e7)

  var h = mix64(hIn, uint64(res.r))
  h = mix64(h, uint64(res.deflations))
  h = mix64(h, gkXxh64(addr qs[0], csize_t(res.r * sizeof(int64)), seed))
  h = mix64(h, uint64(roundToI64(relErr * 1e13)))
  h = mix64(h, uint64(roundToI64(orthoU * 1e13)))
  h = mix64(h, uint64(roundToI64(orthoV * 1e13)))
  h

proc runWorkload(): uint64 =
  var h = 0xCBF29CE484222325'u64

  # Case 1: Tall dense matrix (52x36) with graded singular spectrum
  let a1 = buildDenseMatrix(52, 36, 4.5, 36, 0x123456789ABCDEF0'u64)
  h = foldCase(h, a1, 52, 36, 0x101'u64)

  # Case 2: Wide dense matrix (32x48) exercising transposed path
  let a2 = buildDenseMatrix(32, 48, 3.0, 32, 0x0F1E2D3C4B5A6978'u64)
  h = foldCase(h, a2, 32, 48, 0x202'u64)

  # Case 3: Square 56x56 dense Hankel-perturbed ill-conditioned matrix
  let a3 = buildClusteredMatrix(56, 56, 0xCAFEBABE13572468'u64)
  h = foldCase(h, a3, 56, 56, 0x303'u64)

  # Case 4: Rank-deficient 40x40 matrix of rank 24 (forces zero-diagonal chasing)
  let a4 = buildDenseMatrix(40, 40, 2.5, 24, 0x9988776655443322'u64)
  h = foldCase(h, a4, 40, 40, 0x404'u64)

  # Case 5: Spiked 60x44 covariance matrix
  let a5 = buildDenseMatrix(60, 44, 6.0, 44, 0xDEAD00BEEF112233'u64)
  h = foldCase(h, a5, 60, 44, 0x505'u64)

  h

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
