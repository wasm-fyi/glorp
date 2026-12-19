{.push checks: off.}

import almgren_chriss

proc glorp_heap_reset() {.importc.}

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  return x xor (x shr 31)

proc f64Bits(v: float64): uint64 {.inline.} =
  cast[uint64](v)

var gTraj: AcTrajectory
var gTwapTraj: AcTrajectory

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var acc: uint64 = 14695981039346656037'u64

  # 6 institutional basket orders (large-cap equity, mid-cap, ETF, FX-linked ADR)
  const NUM_ORDERS = 6
  const LAMBDAS: array[5, float64] = [1.0e-8, 2.5e-6, 1.5e-5, 8.0e-5, 3.5e-4]

  for ordIdx in 0..<NUM_ORDERS:
    let fIdx = float64(ordIdx + 1)
    let totalShares = 120000.0 + fIdx * 85000.0
    let horizon = 0.5 + float64(ordIdx mod 3) * 0.5
    let slices = int32(24 + (ordIdx * 16))
    let sigma = 0.65 + fIdx * 0.28
    let eta = 1.8e-6 + fIdx * 0.55e-6
    let gamma = 2.4e-7 + fIdx * 0.8e-7
    let eps = 0.015 + fIdx * 0.008

    # Compute TWAP baseline (lambda ~ 0)
    let twapParams = AcOrderParams(
      totalShares: totalShares,
      horizonDays: horizon,
      numSlices: slices,
      sigmaDaily: sigma,
      etaTemp: eta,
      gammaPerm: gamma,
      epsilonSpread: eps,
      lambdaRisk: 1.0e-12
    )
    solveAlmgrenChriss(twapParams, gTwapTraj)

    for lamIdx in 0..<5:
      let params = AcOrderParams(
        totalShares: totalShares,
        horizonDays: horizon,
        numSlices: slices,
        sigmaDaily: sigma,
        etaTemp: eta,
        gammaPerm: gamma,
        epsilonSpread: eps,
        lambdaRisk: LAMBDAS[lamIdx]
      )
      solveAlmgrenChriss(params, gTraj)

      # Verify utility improvement over naive TWAP under this risk aversion
      let twapUtility = gTwapTraj.expectedShortfall + LAMBDAS[lamIdx] * gTwapTraj.varianceShortfall
      let savings = twapUtility - gTraj.utilityCost
      if savings < -1.0e-6:
        return 0xDEAD0000'u64 or uint64(ordIdx * 16 + lamIdx)

      acc = mix64(acc xor f64Bits(gTraj.expectedShortfall))
      acc = mix64(acc xor f64Bits(gTraj.varianceShortfall))
      acc = mix64(acc xor f64Bits(gTraj.kappa))

      for j in 0..<slices:
        acc = (acc xor uint64(uint32(gTraj.quantTrades[j]))) * 1099511628211'u64

  return acc
