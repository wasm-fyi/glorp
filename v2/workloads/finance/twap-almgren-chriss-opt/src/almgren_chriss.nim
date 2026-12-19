{.push checks: off.}

{.compile: "ac_simd.c".}
{.pragma: ac_hdr, header: "ac_simd.h".}

proc ac_sum_sq_f64x2*(arr: ptr float64, count: int32): float64 {.importc, ac_hdr.}
proc ac_quantize_shares_sat*(shares: float64): int32 {.importc, ac_hdr.}

const MAX_SLICES* = 128

type
  AcOrderParams* = object
    totalShares*: float64
    horizonDays*: float64
    numSlices*: int32
    sigmaDaily*: float64     # daily volatility ($/share/sqrt(day))
    etaTemp*: float64        # temporary impact coeff
    gammaPerm*: float64      # permanent impact coeff
    epsilonSpread*: float64  # half bid-ask spread ($/share)
    lambdaRisk*: float64     # CARA risk aversion (1/$)

  AcTrajectory* = object
    holdings*: array[MAX_SLICES + 1, float64]
    trades*: array[MAX_SLICES, float64]
    quantTrades*: array[MAX_SLICES, int32]
    expectedShortfall*: float64
    varianceShortfall*: float64
    utilityCost*: float64
    kappa*: float64

proc pureExp*(x_in: float64): float64 =
  if x_in > 700.0: return 1.0e304
  if x_in < -700.0: return 0.0
  # Range reduction: x = k * ln(2) + r
  const LN2 = 0.69314718055994530942
  const INV_LN2 = 1.44269504088896340736
  let kf = float64(ac_quantize_shares_sat(x_in * INV_LN2))
  let k = int32(kf)
  let r = x_in - kf * LN2
  # 9-term Taylor polynomial on |r| <= 0.35
  var term = 1.0
  var sum = 1.0
  for i in 1..11:
    term = term * r / float64(i)
    sum += term
  # Scale by 2^k
  if k > 0:
    var p = 1.0
    for _ in 0..<k:
      p *= 2.0
    return sum * p
  elif k < 0:
    var p = 1.0
    for _ in 0..<(-k):
      p *= 0.5
    return sum * p
  else:
    return sum

proc pureSqrt*(x: float64): float64 =
  if x <= 0.0: return 0.0
  var g = if x > 1.0: x * 0.5 else: 1.0
  for _ in 0..<18:
    g = 0.5 * (g + x / g)
  return g

proc pureLn*(x_in: float64): float64 =
  if x_in <= 0.0: return -1.0e30
  var x = x_in
  var k = 0
  while x > 1.4142135623730951:
    x *= 0.5
    k += 1
  while x < 0.7071067811865476:
    x *= 2.0
    k -= 1
  let y = (x - 1.0) / (x + 1.0)
  let y2 = y * y
  var term = y
  var sum = 0.0
  for i in 0..9:
    sum += term / float64(2 * i + 1)
    term *= y2
  const LN2 = 0.69314718055994530942
  return 2.0 * sum + float64(k) * LN2

proc pureSinh*(x: float64): float64 {.inline.} =
  if x > -1.0e-5 and x < 1.0e-5:
    let x3 = x * x * x
    return x + x3 / 6.0
  let ep = pureExp(x)
  let em = pureExp(-x)
  return 0.5 * (ep - em)

proc pureAcosh*(y: float64): float64 {.inline.} =
  if y <= 1.0: return 0.0
  return pureLn(y + pureSqrt(y * y - 1.0))

proc solveAlmgrenChriss*(p: AcOrderParams; traj: var AcTrajectory) =
  let n = if p.numSlices > MAX_SLICES: MAX_SLICES else: p.numSlices
  let tau = p.horizonDays / float64(n)
  # Effective temporary impact eta_tilde = eta - 0.5 * gamma * tau
  var etaTilde = p.etaTemp - 0.5 * p.gammaPerm * tau
  if etaTilde < p.etaTemp * 0.1:
    etaTilde = p.etaTemp * 0.1

  let kappaSq = (p.lambdaRisk * p.sigmaDaily * p.sigmaDaily) / etaTilde
  let arg = 1.0 + 0.5 * kappaSq * tau * tau
  let kappaTau = pureAcosh(arg)
  let kappa = kappaTau / tau
  traj.kappa = kappa

  let denom = pureSinh(kappa * p.horizonDays)
  if denom <= 1.0e-12:
    # Risk-neutral limit: collapses to pure TWAP
    for j in 0..n:
      traj.holdings[j] = p.totalShares * (1.0 - float64(j) / float64(n))
  else:
    for j in 0..n:
      let remT = p.horizonDays - float64(j) * tau
      traj.holdings[j] = p.totalShares * (pureSinh(kappa * remT) / denom)
  traj.holdings[0] = p.totalShares
  traj.holdings[n] = 0.0

  # Compute discrete share schedule and quantize via saturating float-to-int
  var absTradeSum = 0.0
  var sqTradeSum = 0.0
  var remainingInt = ac_quantize_shares_sat(p.totalShares)
  for j in 0..<n:
    let tr = traj.holdings[j] - traj.holdings[j + 1]
    traj.trades[j] = tr
    let absTr = if tr >= 0.0: tr else: -tr
    absTradeSum += absTr
    sqTradeSum += tr * tr
    if j == n - 1:
      traj.quantTrades[j] = remainingInt
    else:
      var q = ac_quantize_shares_sat(tr)
      if q > remainingInt: q = remainingInt
      if q < 0: q = 0
      traj.quantTrades[j] = q
      remainingInt -= q

  # Variance uses SIMD128 sum-of-squares over holdings[1..n-1]
  let sumHoldSq = if n > 1: ac_sum_sq_f64x2(addr traj.holdings[1], n - 1) else: 0.0
  traj.varianceShortfall = p.sigmaDaily * p.sigmaDaily * tau * sumHoldSq

  # Expected implementation shortfall
  let permCost = 0.5 * p.gammaPerm * p.totalShares * p.totalShares
  let spreadCost = p.epsilonSpread * absTradeSum
  let tempCost = (etaTilde / tau) * sqTradeSum
  traj.expectedShortfall = permCost + spreadCost + tempCost
  traj.utilityCost = traj.expectedShortfall + p.lambdaRisk * traj.varianceShortfall
