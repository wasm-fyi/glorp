{.push checks: off.}

import linalg

proc c_exp(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

const
  NUM_TENORS* = 11
  TENORS*: array[NUM_TENORS, float64] = [
    0.25'f64, 0.5'f64, 1.0'f64, 2.0'f64, 3.0'f64,
    5.0'f64, 7.0'f64, 10.0'f64, 15.0'f64, 20.0'f64, 30.0'f64
  ]
  TENOR_WEIGHTS*: array[NUM_TENORS, float64] = [
    0.8'f64, 1.0'f64, 1.2'f64, 1.4'f64, 1.2'f64,
    1.4'f64, 1.1'f64, 1.5'f64, 1.0'f64, 1.1'f64, 1.3'f64
  ]

type
  NssParams* = object
    beta0*: float64
    beta1*: float64
    beta2*: float64
    beta3*: float64
    tau1*: float64
    tau2*: float64

  FitReport* = object
    params*: NssParams
    rmseBps*: float64
    maxErrBps*: float64
    iters*: int
    fwd1Y*: float64
    fwd5Y*: float64
    fwd10Y*: float64
    fwd30Y*: float64

proc nssBasis*(t, tau1, tau2: float64, b0, b1, b2, b3: var float64) {.inline.} =
  b0 = 1.0
  let u1 = t / tau1
  let e1 = c_exp(-u1)
  let phi1 = if u1 < 1e-7: 1.0 - 0.5 * u1 + (u1 * u1) / 6.0 else: (1.0 - e1) / u1
  b1 = phi1
  b2 = phi1 - e1

  let u2 = t / tau2
  let e2 = c_exp(-u2)
  let phi2 = if u2 < 1e-7: 1.0 - 0.5 * u2 + (u2 * u2) / 6.0 else: (1.0 - e2) / u2
  b3 = phi2 - e2

proc spotRate*(p: NssParams, t: float64): float64 {.inline.} =
  if t <= 1e-9:
    return p.beta0 + p.beta1
  var b0, b1, b2, b3: float64
  nssBasis(t, p.tau1, p.tau2, b0, b1, b2, b3)
  p.beta0 * b0 + p.beta1 * b1 + p.beta2 * b2 + p.beta3 * b3

proc forwardRate*(p: NssParams, t: float64): float64 {.inline.} =
  if t <= 1e-9:
    return p.beta0 + p.beta1
  let u1 = t / p.tau1
  let e1 = c_exp(-u1)
  let u2 = t / p.tau2
  let e2 = c_exp(-u2)
  p.beta0 + p.beta1 * e1 + p.beta2 * u1 * e1 + p.beta3 * u2 * e2

proc discountFactor*(p: NssParams, t: float64): float64 {.inline.} =
  let y = spotRate(p, t)
  c_exp(-y * t)

# Semi-annual Treasury par yield (or money-market annualized discount yield for <= 0.5Y)
proc parYield*(p: NssParams, t: float64): float64 =
  if t <= 0.5001:
    let df = discountFactor(p, t)
    return 2.0 * (c_exp(spotRate(p, t) * 0.5) - 1.0)
  let periods = int(t * 2.0 + 0.5)
  var pvCoupons = 0.0
  for k in 1 .. periods:
    pvCoupons += discountFactor(p, 0.5 * float64(k))
  let dfT = discountFactor(p, 0.5 * float64(periods))
  if pvCoupons <= 1e-12:
    return spotRate(p, t)
  2.0 * (1.0 - dfT) / pvCoupons

proc evalParObjective(p: NssParams, targetPar: array[NUM_TENORS, float64], res: var array[NUM_TENORS, float64]): float64 =
  var sse = 0.0
  for i in 0 ..< NUM_TENORS:
    let r = TENOR_WEIGHTS[i] * (parYield(p, TENORS[i]) - targetPar[i])
    res[i] = r
    sse += r * r
  sse

proc fitLinearBetaGivenTaus(
  tau1, tau2: float64,
  targetSpotApprox: array[NUM_TENORS, float64],
  betaOut: var Vec4
): float64 =
  var jtJ: Mat4
  var jtr: Vec4
  for r in 0 ..< 4:
    jtr[r] = 0.0
    for c in 0 ..< 4:
      jtJ[r][c] = 0.0

  var phi: array[4, float64]
  for i in 0 ..< NUM_TENORS:
    nssBasis(TENORS[i], tau1, tau2, phi[0], phi[1], phi[2], phi[3])
    let w = TENOR_WEIGHTS[i] * TENOR_WEIGHTS[i]
    for r in 0 ..< 4:
      jtr[r] += w * phi[r] * targetSpotApprox[i]
      for c in 0 ..< 4:
        jtJ[r][c] += w * phi[r] * phi[c]

  # Small Tikhonov regularization for numerical stability when tau1 ~ tau2
  for d in 0 ..< 4:
    jtJ[d][d] += 1e-8

  if not solveLinear4(jtJ, jtr, betaOut):
    return 1e18

  var sse = 0.0
  for i in 0 ..< NUM_TENORS:
    nssBasis(TENORS[i], tau1, tau2, phi[0], phi[1], phi[2], phi[3])
    let y = betaOut[0]*phi[0] + betaOut[1]*phi[1] + betaOut[2]*phi[2] + betaOut[3]*phi[3]
    let diff = TENOR_WEIGHTS[i] * (y - targetSpotApprox[i])
    sse += diff * diff
  sse

proc getParam(p: NssParams, idx: int): float64 {.inline.} =
  case idx
  of 0: p.beta0
  of 1: p.beta1
  of 2: p.beta2
  of 3: p.beta3
  of 4: p.tau1
  else: p.tau2

proc setParam(p: var NssParams, idx: int, val: float64) {.inline.} =
  case idx
  of 0: p.beta0 = val
  of 1: p.beta1 = val
  of 2: p.beta2 = val
  of 3: p.beta3 = val
  of 4: p.tau1 = val
  else: p.tau2 = val

proc clampParams(p: var NssParams) =
  if p.beta0 < -0.02: p.beta0 = -0.02
  if p.beta0 > 0.20: p.beta0 = 0.20
  if p.beta1 < -0.15: p.beta1 = -0.15
  if p.beta1 > 0.15: p.beta1 = 0.15
  if p.beta2 < -0.25: p.beta2 = -0.25
  if p.beta2 > 0.25: p.beta2 = 0.25
  if p.beta3 < -0.25: p.beta3 = -0.25
  if p.beta3 > 0.25: p.beta3 = 0.25
  if p.tau1 < 0.25: p.tau1 = 0.25
  if p.tau1 > 12.0: p.tau1 = 12.0
  if p.tau2 < 0.50: p.tau2 = 0.50
  if p.tau2 > 22.0: p.tau2 = 22.0

proc fitNssParYields*(obsPar: array[NUM_TENORS, float64]): FitReport =
  # Stage 1: Coarse grid search over (tau1, tau2) using exact 4x4 linear projection
  # on continuous-equivalent spot proxies y ~ 2 * ln(1 + par/2)
  var spotProxy: array[NUM_TENORS, float64]
  for i in 0 ..< NUM_TENORS:
    let c = obsPar[i]
    spotProxy[i] = if c > -0.9: 2.0 * (c * 0.5 - (c * c) * 0.125) else: c

  let tau1Grid = [0.7'f64, 1.3'f64, 2.2'f64, 3.8'f64]
  let tau2Grid = [2.5'f64, 5.0'f64, 8.5'f64, 13.0'f64]

  var bestInitSse = 1e30
  var cur = NssParams(beta0: 0.04, beta1: -0.01, beta2: 0.0, beta3: 0.0, tau1: 1.5, tau2: 6.0)
  var betaVec: Vec4

  for t1 in tau1Grid:
    for t2 in tau2Grid:
      if c_fabs(t1 - t2) < 0.4:
        continue
      let sse = fitLinearBetaGivenTaus(t1, t2, spotProxy, betaVec)
      if sse < bestInitSse:
        bestInitSse = sse
        cur = NssParams(
          beta0: betaVec[0],
          beta1: betaVec[1],
          beta2: betaVec[2],
          beta3: betaVec[3],
          tau1: t1,
          tau2: t2
        )

  # Stage 2: Damped Gauss-Newton (Levenberg-Marquardt) directly on exact Treasury par yields
  var rCur: array[NUM_TENORS, float64]
  var rPlus: array[NUM_TENORS, float64]
  var rMinus: array[NUM_TENORS, float64]
  var jac: array[NUM_TENORS, array[6, float64]]

  var sseCur = evalParObjective(cur, obsPar, rCur)
  var lambda = 1e-4
  var totalIters = 0

  for iter in 0 ..< 32:
    totalIters = iter + 1
    # Central-difference Jacobian wrt all 6 NSS parameters
    for j in 0 ..< 6:
      let baseVal = getParam(cur, j)
      let h = if j < 4: 1e-5 else: 1e-4 * (if baseVal > 1.0: baseVal else: 1.0)
      var pPlus = cur
      var pMinus = cur
      setParam(pPlus, j, baseVal + h)
      setParam(pMinus, j, baseVal - h)
      discard evalParObjective(pPlus, obsPar, rPlus)
      discard evalParObjective(pMinus, obsPar, rMinus)
      let inv2h = 0.5 / h
      for i in 0 ..< NUM_TENORS:
        jac[i][j] = (rPlus[i] - rMinus[i]) * inv2h

    var jtJ: Mat6
    var g: Vec6
    for r in 0 ..< 6:
      g[r] = 0.0
      for c in 0 ..< 6:
        jtJ[r][c] = 0.0

    for i in 0 ..< NUM_TENORS:
      for r in 0 ..< 6:
        g[r] -= jac[i][r] * rCur[i]
        for c in 0 ..< 6:
          jtJ[r][c] += jac[i][r] * jac[i][c]

    var accepted = false
    for retry in 0 ..< 6:
      var damped = jtJ
      for d in 0 ..< 6:
        damped[d][d] += lambda * (if damped[d][d] > 1e-6: damped[d][d] else: 1e-6) + 1e-9

      var step: Vec6
      if solveLinear6(damped, g, step):
        var cand = cur
        for j in 0 ..< 6:
          var dv = step[j]
          let maxStep = if j < 4: 0.025 else: 0.8
          if dv > maxStep: dv = maxStep
          if dv < -maxStep: dv = -maxStep
          setParam(cand, j, getParam(cand, j) + dv)
        clampParams(cand)

        var rCand: array[NUM_TENORS, float64]
        let sseCand = evalParObjective(cand, obsPar, rCand)
        if sseCand < sseCur:
          let improvement = sseCur - sseCand
          cur = cand
          rCur = rCand
          sseCur = sseCand
          lambda *= 0.35
          if lambda < 1e-9: lambda = 1e-9
          accepted = true
          if improvement < 1e-13:
            lambda = -1.0 # signal convergence
          break
      lambda *= 4.0

    if lambda < 0.0:
      break
    if not accepted and lambda > 1e6:
      break

  var sqErrUnweighted = 0.0
  var maxErr = 0.0
  for i in 0 ..< NUM_TENORS:
    let err = c_fabs(parYield(cur, TENORS[i]) - obsPar[i])
    sqErrUnweighted += err * err
    if err > maxErr:
      maxErr = err

  FitReport(
    params: cur,
    rmseBps: c_sqrt(sqErrUnweighted / float64(NUM_TENORS)) * 10000.0,
    maxErrBps: maxErr * 10000.0,
    iters: totalIters,
    fwd1Y: forwardRate(cur, 1.0),
    fwd5Y: forwardRate(cur, 5.0),
    fwd10Y: forwardRate(cur, 10.0),
    fwd30Y: forwardRate(cur, 30.0)
  )
