{.push checks: off.}

proc c_log(x: float64): float64 {.importc: "log".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt".}

proc dns_compute_loadings*(taus: ptr float64, lambda: float64, H_out: ptr float64, n_mat: cint) {.importc.}
proc dns_predict_yields_simd*(H: ptr float64, x3: ptr float64, y_obs: ptr float64,
                              y_pred: ptr float64, innov: ptr float64, n_mat: cint) {.importc.}
proc dns_build_innov_cov_simd*(H: ptr float64, P3x3: ptr float64, R_diag: ptr float64,
                               S_out: ptr float64, n_mat: cint) {.importc.}
proc dns_quantize_sat_i64*(x: float64, scale: float64): int64 {.importc.}

const
  NUM_MAT* = 12
  STATE_DIM* = 3
  LOG_2PI* = 1.83787706640934548356

let MATURITIES*: array[NUM_MAT, float64] = [
  0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 15.0, 20.0, 25.0, 30.0
]

type
  DnsKalman* = object
    lambda*: float64
    x*: array[4, float64]          # [Level, Slope, Curvature, 0]
    mu*: array[3, float64]         # Long-run factor means
    A*: array[3, array[3, float64]] # VAR(1) state transition matrix
    Q*: array[3, array[3, float64]] # Process noise covariance
    P*: array[12, float64]         # 3x4 padded state covariance P_t|t
    H*: array[NUM_MAT * 4, float64] # 12x4 padded Diebold-Li loadings
    R_diag*: array[NUM_MAT, float64]
    S*: array[NUM_MAT * NUM_MAT, float64]
    L*: array[NUM_MAT * NUM_MAT, float64]
    K*: array[3 * NUM_MAT, float64]
    yPred*: array[NUM_MAT, float64]
    innov*: array[NUM_MAT, float64]
    logLik*: float64
    sqErrSum*: float64
    steps*: int

proc absD*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc initDnsKalman*(f: var DnsKalman, lambda: float64, rNoiseStd: float64) =
  f.lambda = lambda
  f.logLik = 0.0
  f.sqErrSum = 0.0
  f.steps = 0

  # Default VAR(1) persistence for monthly/weekly Diebold-Li factors
  f.mu = [4.20, -0.80, 0.25]
  f.A = [
    [0.985, 0.008, -0.004],
    [0.012, 0.960,  0.025],
    [-0.005, 0.018, 0.920]
  ]
  f.Q = [
    [0.032, 0.004, -0.002],
    [0.004, 0.055,  0.006],
    [-0.002, 0.006, 0.085]
  ]
  f.x = [3.50, 0.0, 0.0, 0.0]

  for i in 0..<12:
    f.P[i] = 0.0
  f.P[0 * 4 + 0] = 2.0
  f.P[1 * 4 + 1] = 2.0
  f.P[2 * 4 + 2] = 2.0

  for m in 0..<NUM_MAT:
    f.R_diag[m] = rNoiseStd * rNoiseStd

  dns_compute_loadings(unsafeAddr MATURITIES[0], lambda, addr f.H[0], cint(NUM_MAT))

proc choleskyDecomp12(S: ptr float64, L: ptr float64, n: int): bool =
  let sa = cast[ptr UncheckedArray[float64]](S)
  let la = cast[ptr UncheckedArray[float64]](L)
  for i in 0..<(n * n):
    la[i] = 0.0
  for i in 0..<n:
    for j in 0..i:
      var sum = sa[i * n + j]
      for k in 0..<j:
        sum -= la[i * n + k] * la[j * n + k]
      if i == j:
        if sum <= 1e-14:
          return false
        la[i * n + j] = c_sqrt(sum)
      else:
        la[i * n + j] = sum / la[j * n + j]
  return true

proc choleskySolve12(L: ptr float64, b: ptr float64, x: ptr float64, n: int) =
  let la = cast[ptr UncheckedArray[float64]](L)
  let ba = cast[ptr UncheckedArray[float64]](b)
  let xa = cast[ptr UncheckedArray[float64]](x)
  var y: array[NUM_MAT, float64]
  for i in 0..<n:
    var sum = ba[i]
    for k in 0..<i:
      sum -= la[i * n + k] * y[k]
    y[i] = sum / la[i * n + i]
  var i = n - 1
  while i >= 0:
    var sum = y[i]
    for k in (i + 1)..<n:
      sum -= la[k * n + i] * xa[k]
    xa[i] = sum / la[i * n + i]
    i -= 1

proc stepDnsKalman*(f: var DnsKalman, yObs: ptr float64): bool =
  # 1. Time Update (Predict): x_pred = mu + A * (x - mu), P_pred = A * P * A^T + Q
  var dx: array[3, float64]
  for i in 0..<3:
    dx[i] = f.x[i] - f.mu[i]

  var xPred: array[4, float64]
  for i in 0..<3:
    var s = f.mu[i]
    for j in 0..<3:
      s += f.A[i][j] * dx[j]
    xPred[i] = s
  xPred[3] = 0.0

  var AP: array[3, array[3, float64]]
  for i in 0..<3:
    for j in 0..<3:
      var s = 0.0
      for k in 0..<3:
        s += f.A[i][k] * f.P[k * 4 + j]
      AP[i][j] = s

  var Ppred: array[12, float64]
  for i in 0..<3:
    for j in 0..<3:
      var s = f.Q[i][j]
      for k in 0..<3:
        s += AP[i][k] * f.A[j][k]
      Ppred[i * 4 + j] = s
    Ppred[i * 4 + 3] = 0.0

  # 2. Innovation & S = H * Ppred * H^T + R (SIMD128)
  dns_predict_yields_simd(addr f.H[0], addr xPred[0], yObs, addr f.yPred[0], addr f.innov[0], cint(NUM_MAT))
  dns_build_innov_cov_simd(addr f.H[0], addr Ppred[0], addr f.R_diag[0], addr f.S[0], cint(NUM_MAT))

  if not choleskyDecomp12(addr f.S[0], addr f.L[0], NUM_MAT):
    return false

  # 3. Innovation log-likelihood: -0.5 * (M*ln(2pi) + 2*sum ln(L_ii) + v^T S^{-1} v)
  var logDet = 0.0
  for i in 0..<NUM_MAT:
    logDet += 2.0 * c_log(f.L[i * NUM_MAT + i])

  var sInvV: array[NUM_MAT, float64]
  choleskySolve12(addr f.L[0], addr f.innov[0], addr sInvV[0], NUM_MAT)

  var quad = 0.0
  for i in 0..<NUM_MAT:
    quad += f.innov[i] * sInvV[i]
    f.sqErrSum += f.innov[i] * f.innov[i]

  f.logLik += -0.5 * (float64(NUM_MAT) * LOG_2PI + logDet + quad)

  # 4. Kalman Gain K = Ppred * H^T * S^{-1} (3 x 12)
  # Solve S * K^T = H * Ppred column-by-column for each of 3 state factors
  for s in 0..<3:
    var rhs: array[NUM_MAT, float64]
    var sol: array[NUM_MAT, float64]
    for m in 0..<NUM_MAT:
      var acc = 0.0
      for k in 0..<3:
        acc += f.H[m * 4 + k] * Ppred[k * 4 + s]
      rhs[m] = acc
    choleskySolve12(addr f.L[0], addr rhs[0], addr sol[0], NUM_MAT)
    for m in 0..<NUM_MAT:
      f.K[s * NUM_MAT + m] = sol[m]

  # 5. State Update: x_t|t = x_pred + K * innov
  for s in 0..<3:
    var upd = xPred[s]
    for m in 0..<NUM_MAT:
      upd += f.K[s * NUM_MAT + m] * f.innov[m]
    f.x[s] = upd

  # 6. Joseph-form PSD Covariance Update: P = (I - KH) Ppred (I - KH)^T + K R K^T
  var IKH: array[3, array[3, float64]]
  for i in 0..<3:
    for j in 0..<3:
      var kh = 0.0
      for m in 0..<NUM_MAT:
        kh += f.K[i * NUM_MAT + m] * f.H[m * 4 + j]
      IKH[i][j] = (if i == j: 1.0 else: 0.0) - kh

  var tempP: array[3, array[3, float64]]
  for i in 0..<3:
    for j in 0..<3:
      var acc = 0.0
      for k in 0..<3:
        acc += IKH[i][k] * Ppred[k * 4 + j]
      tempP[i][j] = acc

  for i in 0..<3:
    for j in i..<3:
      var acc = 0.0
      for k in 0..<3:
        acc += tempP[i][k] * IKH[j][k]
      for m in 0..<NUM_MAT:
        acc += f.K[i * NUM_MAT + m] * f.R_diag[m] * f.K[j * NUM_MAT + m]
      f.P[i * 4 + j] = acc
      f.P[j * 4 + i] = acc

  f.steps += 1
  return true

proc forecastYield*(f: DnsKalman, horizonSteps: int, matIdx: int): float64 =
  var xh: array[3, float64]
  for i in 0..<3:
    xh[i] = f.x[i]
  for _ in 0..<horizonSteps:
    var nxt: array[3, float64]
    for i in 0..<3:
      var s = f.mu[i]
      for j in 0..<3:
        s += f.A[i][j] * (xh[j] - f.mu[j])
      nxt[i] = s
    xh = nxt
  return f.H[matIdx * 4 + 0] * xh[0] + f.H[matIdx * 4 + 1] * xh[1] + f.H[matIdx * 4 + 2] * xh[2]
