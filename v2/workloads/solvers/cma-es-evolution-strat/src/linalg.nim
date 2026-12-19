proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_log*(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc c_exp*(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_pow*(x, y: float64): float64 {.importc: "pow", header: "<math.h>".}
proc c_fabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

proc simdDot*(a, b: ptr float64, n: cint): float64 {.importc: "simd_dot_f64".}
proc simdMatvec*(M, v, dst: ptr float64, n: cint) {.importc: "simd_matvec_f64".}
proc simdOuterAccum*(C, y: ptr float64, weight: float64, n: cint) {.importc: "simd_outer_accum_f64".}
proc simdScaleMat*(C: ptr float64, factor: float64, n2: cint) {.importc: "simd_scale_mat_f64".}

const PI_VAL* = 3.14159265358979323846

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc randUniform*(state: var uint64): float64 {.inline.} =
  let u = splitmix64(state) shr 11
  float64(u) * (1.0 / 9007199254740992.0)

proc randGaussian*(state: var uint64): float64 =
  var u1 = randUniform(state)
  if u1 < 1e-12: u1 = 1e-12
  let u2 = randUniform(state)
  c_sqrt(-2.0 * c_log(u1)) * c_cos(2.0 * PI_VAL * u2)

## Symmetric Jacobi eigendecomposition: A = B * diag(D^2) * B^T
## A is copied into scratch `work` (n x n); B is initialized to I and accumulated.
proc jacobiEigenSym*(C: seq[float64], B: var seq[float64], D: var seq[float64],
                     invSqrtC: var seq[float64], n: int): int =
  var A = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in i ..< n:
      let sym = 0.5 * (C[i * n + j] + C[j * n + i])
      A[i * n + j] = sym
      A[j * n + i] = sym
    for j in 0 ..< n:
      B[i * n + j] = if i == j: 1.0 else: 0.0

  var sweeps = 0
  let maxSweeps = 35 * n * n
  while sweeps < maxSweeps:
    var p = 0
    var q = 1
    var maxOff = 0.0
    for i in 0 ..< n:
      for j in i + 1 ..< n:
        let v = c_fabs(A[i * n + j])
        if v > maxOff:
          maxOff = v
          p = i
          q = j
    if maxOff < 1e-12:
      break
    inc sweeps

    let app = A[p * n + p]
    let aqq = A[q * n + q]
    let apq = A[p * n + q]
    let tau = (aqq - app) / (2.0 * apq)
    let t = if tau >= 0.0:
      1.0 / (tau + c_sqrt(1.0 + tau * tau))
    else:
      -1.0 / (-tau + c_sqrt(1.0 + tau * tau))
    let c = 1.0 / c_sqrt(1.0 + t * t)
    let s = t * c

    A[p * n + p] = app - t * apq
    A[q * n + q] = aqq + t * apq
    A[p * n + q] = 0.0
    A[q * n + p] = 0.0

    for k in 0 ..< n:
      if k != p and k != q:
        let akp = A[k * n + p]
        let akq = A[k * n + q]
        let np = c * akp - s * akq
        let nq = s * akp + c * akq
        A[k * n + p] = np
        A[p * n + k] = np
        A[k * n + q] = nq
        A[q * n + k] = nq

    for k in 0 ..< n:
      let bkp = B[k * n + p]
      let bkq = B[k * n + q]
      B[k * n + p] = c * bkp - s * bkq
      B[k * n + q] = s * bkp + c * bkq

  for i in 0 ..< n:
    var lam = A[i * n + i]
    if lam < 1e-24: lam = 1e-24
    D[i] = c_sqrt(lam)

  # Compute invSqrtC = B * diag(1 / D) * B^T
  for i in 0 ..< n:
    for j in i ..< n:
      var sum = 0.0
      for k in 0 ..< n:
        sum += (B[i * n + k] * B[j * n + k]) / D[k]
      invSqrtC[i * n + j] = sum
      invSqrtC[j * n + i] = sum

  sweeps
