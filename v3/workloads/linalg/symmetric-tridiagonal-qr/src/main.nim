import std/math
import tridiag_qr

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc stqrXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "stqr_xxh64", cdecl.}
proc stqrTrap() {.importc: "stqr_trap", cdecl, noreturn.}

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

proc foldEigenCase(hIn: uint64, alpha, beta: seq[float64], seed: uint64): uint64 =
  let res = solveSymmetricTridiagQR(alpha, beta)
  let (eigRes, orthoErr) = verifyTridiagResiduals(alpha, beta, res)
  if not (eigRes < 1e-11 and orthoErr < 1e-11):
    stqrTrap()

  var qEvals = newSeq[int64](res.n)
  for i in 0 ..< res.n:
    qEvals[i] = roundToI64(res.evals[i] * 1e7)

  var h = mix64(hIn, uint64(res.n))
  h = mix64(h, uint64(res.deflations))
  h = mix64(h, stqrXxh64(addr qEvals[0], csize_t(res.n * sizeof(int64)), seed))
  h = mix64(h, uint64(roundToI64(eigRes * 1e14)))
  h = mix64(h, uint64(roundToI64(orthoErr * 1e14)))
  h

proc runWorkload(): uint64 =
  var h = 0xCBF29CE484222325'u64

  # Case 1: Wilkinson W_31^+ matrix (nearly degenerate eigenvalue pairs)
  let n1 = 31
  var a1 = newSeq[float64](n1)
  var b1 = newSeq[float64](n1 - 1)
  for i in 0 ..< n1:
    a1[i] = float64(abs(15 - i))
  for i in 0 ..< (n1 - 1):
    b1[i] = 1.0
  h = foldEigenCase(h, a1, b1, 0x101'u64)

  # Case 2: 1D Discrete Laplacian (n=48)
  let n2 = 48
  var a2 = newSeq[float64](n2)
  var b2 = newSeq[float64](n2 - 1)
  for i in 0 ..< n2:
    a2[i] = 2.0
  for i in 0 ..< (n2 - 1):
    b2[i] = -1.0
  h = foldEigenCase(h, a2, b2, 0x202'u64)

  # Case 3: Seeded graded oscillatory symmetric tridiagonal (n=40)
  let n3 = 40
  var rng = 0xABCDEF0123456789'u64
  var a3 = newSeq[float64](n3)
  var b3 = newSeq[float64](n3 - 1)
  for i in 0 ..< n3:
    let u = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
    a3[i] = 3.5 * sin(0.29 * float64(i + 1)) + 0.8 * u
  for i in 0 ..< (n3 - 1):
    let u = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0
    b3[i] = 0.25 + 1.15 * u
  h = foldEigenCase(h, a3, b3, 0x303'u64)

  h

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
