import std/math
import trench

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc trenchXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "trench_xxh64", cdecl.}

proc mix64(h: uint64, x: uint64): uint64 =
  var z = h xor x
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc roundToI64(v: float64): int64 =
  if v >= 0.0: int64(v + 0.5) else: int64(v - 0.5)

proc foldCase(hIn: uint64, tGen: seq[float64], seed: uint64): uint64 =
  let res = trenchInvert(tGen)
  let (mulErr, symErr, persymErr) = verifyTrenchResiduals(tGen, res)
  if not (mulErr < 1e-10 and symErr < 1e-11 and persymErr < 1e-11):
    trenchTrap()

  let n = res.n
  var qInv = newSeq[int64](n * n)
  for i in 0 ..< (n * n):
    qInv[i] = roundToI64(res.inv[i] * 1e6)

  var h = mix64(hIn, uint64(n))
  h = mix64(h, uint64(roundToI64(res.gamma * 1e7)))
  h = mix64(h, uint64(roundToI64(res.minBeta * 1e7)))
  h = mix64(h, trenchXxh64(addr qInv[0], csize_t(n * n * sizeof(int64)), seed))
  h = mix64(h, uint64(roundToI64(mulErr * 1e14)))
  h

proc runWorkload(): uint64 =
  var h = 0xCBF29CE484222325'u64

  # Case 1: Kac-Murdock-Szego covariance Toeplitz (n=64, rho=0.78)
  let n1 = 64
  var t1 = newSeq[float64](n1)
  var rhoPow = 1.0
  for k in 0 ..< n1:
    t1[k] = 2.4 * rhoPow
    rhoPow *= 0.78
  h = foldCase(h, t1, 0x101'u64)

  # Case 2: Damped oscillatory AR(2) Toeplitz (n=72)
  let n2 = 72
  var t2 = newSeq[float64](n2)
  var rPow = 1.0
  for k in 0 ..< n2:
    t2[k] = 1.8 * rPow * cos(0.45 * float64(k))
    rPow *= 0.91
  h = foldCase(h, t2, 0x202'u64)

  # Case 3: Fractional Gaussian Noise autocorrelation Toeplitz (H=0.82, n=56)
  let n3 = 56
  let h2 = 2.0 * 0.82
  var t3 = newSeq[float64](n3)
  t3[0] = 1.0
  for k in 1 ..< n3:
    let kf = float64(k)
    t3[k] = 0.5 * (pow(kf + 1.0, h2) - 2.0 * pow(kf, h2) + pow(kf - 1.0, h2))
  h = foldCase(h, t3, 0x303'u64)

  # Case 4: Indefinite / oscillatory symmetric Toeplitz (n=48)
  let n4 = 48
  var t4 = newSeq[float64](n4)
  t4[0] = 2.5
  var damp = 0.94
  for k in 1 ..< n4:
    t4[k] = (sin(0.63 * float64(k)) / (float64(k) + 0.5)) * damp
    damp *= 0.94
  h = foldCase(h, t4, 0x404'u64)

  h

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
