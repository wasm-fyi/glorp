{.push checks: off.}

import dns_filter

proc glorp_heap_reset() {.importc.}
proc c_cos(x: float64): float64 {.importc: "cos".}
proc c_log(x: float64): float64 {.importc: "log".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt".}

var
  gFilter: DnsKalman
  gYieldObs: array[NUM_MAT, float64]

proc fnv64(h: uint64, v: uint64): uint64 {.inline.} =
  return (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  return z xor (z shr 31)

proc stdNormal(state: var uint64): float64 =
  let r1 = float64(splitmix64(state) shr 11) / 9007199254740992.0
  let r2 = float64(splitmix64(state) shr 11) / 9007199254740992.0
  let u1 = if r1 < 1e-12: 1e-12 else: r1
  return c_sqrt(-2.0 * c_log(u1)) * c_cos(6.283185307179586 * r2)

proc verifyKat(): bool =
  # 1. Exact steady-state factor recovery on noiseless Nelson-Siegel yields
  initDnsKalman(gFilter, 0.7308, 0.002) # Diebold-Li classic lambda = 0.0609/month = 0.7308/yr
  let trueL = 4.65
  let trueS = -1.35
  let trueC = 0.85
  for m in 0..<NUM_MAT:
    gYieldObs[m] = gFilter.H[m * 4 + 0] * trueL + gFilter.H[m * 4 + 1] * trueS + gFilter.H[m * 4 + 2] * trueC

  for step in 0..<64:
    if not stepDnsKalman(gFilter, addr gYieldObs[0]):
      return false

  if absD(gFilter.x[0] - trueL) > 1e-2 or absD(gFilter.x[1] - trueS) > 1e-2 or absD(gFilter.x[2] - trueC) > 2e-2:
    return false

  # 2. Verify 3x3 state covariance symmetry & positive-definiteness
  for i in 0..<3:
    if gFilter.P[i * 4 + i] <= 0.0:
      return false
    for j in (i + 1)..<3:
      if absD(gFilter.P[i * 4 + j] - gFilter.P[j * 4 + i]) > 1e-12:
        return false

  # 3. Verify inverted yield curve regime produces positive Slope factor (short > long)
  initDnsKalman(gFilter, 0.7308, 0.015)
  for m in 0..<NUM_MAT:
    gYieldObs[m] = gFilter.H[m * 4 + 0] * 4.20 + gFilter.H[m * 4 + 1] * 1.40 + gFilter.H[m * 4 + 2] * (-0.50)
  for step in 0..<32:
    if not stepDnsKalman(gFilter, addr gYieldObs[0]):
      return false
  if gFilter.x[1] <= 0.80:
    return false

  return true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyKat():
    return 0xDEAD0001'u64

  let lambdas = [0.7308, 0.6500, 0.8400, 0.5800]
  let initL   = [4.10,   5.20,   3.40,   2.80]
  let initS   = [-1.20,  1.45,  -0.60,  -2.10]
  let initC   = [0.40,  -0.90,   1.35,   0.20]
  let seeds   = [
    0x243F6A8885A308D3'u64,
    0x13198A2E03707344'u64,
    0xA4093822299F31D0'u64,
    0x082EFA98EC4E6C89'u64
  ]

  var h = 14695981039346656037'u64

  for reg in 0..<4:
    initDnsKalman(gFilter, lambdas[reg], 0.035)
    var rng = seeds[reg]
    var latent = [initL[reg], initS[reg], initC[reg]]

    for t in 0..<128:
      # Simulate true latent factor VAR(1) trajectory + shocks
      var nxt: array[3, float64]
      for i in 0..<3:
        var s = gFilter.mu[i]
        for j in 0..<3:
          s += gFilter.A[i][j] * (latent[j] - gFilter.mu[j])
        nxt[i] = s + 0.14 * stdNormal(rng)
      latent = nxt

      # Regime shock at t == 64 (policy pivot)
      if t == 64:
        latent[1] -= 0.75 * float64(reg + 1) * 0.4

      # Synthesize 12-maturity observed yields with idiosyncratic measurement noise
      for m in 0..<NUM_MAT:
        let clean = gFilter.H[m * 4 + 0] * latent[0] +
                    gFilter.H[m * 4 + 1] * latent[1] +
                    gFilter.H[m * 4 + 2] * latent[2]
        gYieldObs[m] = clean + 0.035 * stdNormal(rng)

      if not stepDnsKalman(gFilter, addr gYieldObs[0]):
        return 0xDEAD0002'u64

      if (t and 15) == 15:
        h = fnv64(h, cast[uint64](dns_quantize_sat_i64(gFilter.x[0], 1e6)))
        h = fnv64(h, cast[uint64](dns_quantize_sat_i64(gFilter.x[1], 1e6)))
        h = fnv64(h, cast[uint64](dns_quantize_sat_i64(gFilter.x[2], 1e6)))

    # Hash final diagnostics: log-likelihood, RMSE, 2s10s spread, 12-step 10Y forecast
    let rmse = c_sqrt(gFilter.sqErrSum / float64(gFilter.steps * NUM_MAT))
    let f10y = forecastYield(gFilter, 12, 7)
    let f2y  = forecastYield(gFilter, 12, 3)
    h = fnv64(h, cast[uint64](dns_quantize_sat_i64(gFilter.logLik, 1e4)))
    h = fnv64(h, cast[uint64](dns_quantize_sat_i64(rmse, 1e6)))
    h = fnv64(h, cast[uint64](dns_quantize_sat_i64(f10y - f2y, 1e6)))
    for i in 0..<3:
      h = fnv64(h, cast[uint64](dns_quantize_sat_i64(gFilter.P[i * 4 + i], 1e7)))

  return h
