import std/math
import std/algorithm

proc simd_dgemv(a: ptr float64, x: ptr float64, y: ptr float64, rows: cint, cols: cint) {.importc.}
proc simd_dgemv_t(a: ptr float64, x: ptr float64, y: ptr float64, rows: cint, cols: cint) {.importc.}
proc simd_l2_norm(v: ptr float64, n: cint): float64 {.importc.}
proc simd_scale_vec(v: ptr float64, alpha: float64, n: cint) {.importc.}

const
  NUM_AGES* = 81   # Ages 20..100
  NUM_YEARS* = 50  # Historical years 1975..2024
  PROJ_YEARS* = 45 # Forward projection horizon

type
  MortalityDataset* = object
    ages*: int
    years*: int
    logRates*: seq[float64]   # row-major [ages x years]
    exposures*: seq[float64]  # row-major [ages x years]

  LeeCarterFit* = object
    ax*: seq[float64]
    bx*: seq[float64]
    kt*: seq[float64]
    ktReest*: seq[float64]
    sigma1*: float64
    explainedVar*: float64
    drift*: float64
    vol*: float64
    svdIters*: int

  AnnuityProjection* = object
    lifeExp65*: float64
    meanAnnuity65*: float64
    p95Annuity65*: float64
    p99Annuity65*: float64
    stdAnnuity65*: float64
    scrLongevityRatio*: float64

proc splitmix64(s: var uint64): uint64 {.inline.} =
  s += 0x9E3779B97F4A7C15'u64
  var z = s
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc nextUniform01(s: var uint64): float64 {.inline.} =
  let u = splitmix64(s) shr 11
  (float64(u) + 0.5) / 9007199254740992.0

proc nextGaussian(s: var uint64): float64 {.inline.} =
  let u1 = max(1.0e-12, nextUniform01(s))
  let u2 = nextUniform01(s)
  sqrt(-2.0 * ln(u1)) * cos(2.0 * PI * u2)

proc generateCohortMortality*(
  baseIntercept: float64,
  gompertzSlope: float64,
  makehamC: float64,
  secTrend: float64,
  seed: uint64
): MortalityDataset =
  var ds = MortalityDataset(
    ages: NUM_AGES,
    years: NUM_YEARS,
    logRates: newSeq[float64](NUM_AGES * NUM_YEARS),
    exposures: newSeq[float64](NUM_AGES * NUM_YEARS)
  )
  var rng = seed

  for x in 0 ..< NUM_AGES:
    let age = float64(20 + x)
    # Age sensitivity peaks around retirement ages 55..75 and tapers at extreme old age
    let dx = (age - 62.0) / 22.0
    let bxTrue = 0.008 + 0.014 * exp(-0.5 * dx * dx)
    let logBase = ln(makehamC + exp(baseIntercept + gompertzSlope * age))

    for t in 0 ..< NUM_YEARS:
      let tf = float64(t) - float64(NUM_YEARS - 1) * 0.5
      # Secular improvement + mild wave + small Poisson-like noise
      let ktWave = secTrend * tf + 1.8 * sin(float64(t) * 0.31)
      let noise = 0.012 * nextGaussian(rng)
      let lnM = logBase + bxTrue * ktWave + noise
      ds.logRates[x * NUM_YEARS + t] = lnM

      # Realistic age pyramid exposure (peaks around ages 35..65, declines exponentially >75)
      let ageDelta = (age - 48.0) / 24.0
      let expBase = 120000.0 * exp(-0.5 * ageDelta * ageDelta) * (1.0 + 0.008 * float64(t))
      ds.exposures[x * NUM_YEARS + t] = max(1200.0, expBase)
  ds

proc fitLeeCarter*(ds: MortalityDataset): LeeCarterFit =
  let rows = ds.ages
  let cols = ds.years
  var ax = newSeq[float64](rows)
  var zMat = newSeq[float64](rows * cols)
  var totalFrobSq = 0.0

  for x in 0 ..< rows:
    var sumRow = 0.0
    let base = x * cols
    for t in 0 ..< cols:
      sumRow += ds.logRates[base + t]
    let meanX = sumRow / float64(cols)
    ax[x] = meanX
    for t in 0 ..< cols:
      let v = ds.logRates[base + t] - meanX
      zMat[base + t] = v
      totalFrobSq += v * v

  # Rank-1 SVD via SIMD128-accelerated power iteration on Z * Z^T
  var u = newSeq[float64](rows)
  var v = newSeq[float64](cols)
  let initU = 1.0 / sqrt(float64(rows))
  for x in 0 ..< rows:
    u[x] = initU

  var sigma1 = 0.0
  var iters = 0
  for it in 0 ..< 80:
    iters = it + 1
    simd_dgemv_t(addr zMat[0], addr u[0], addr v[0], cint(rows), cint(cols))
    let nv = simd_l2_norm(addr v[0], cint(cols))
    if nv <= 1.0e-15:
      break
    simd_scale_vec(addr v[0], 1.0 / nv, cint(cols))

    simd_dgemv(addr zMat[0], addr v[0], addr u[0], cint(rows), cint(cols))
    let nu = simd_l2_norm(addr u[0], cint(rows))
    if nu <= 1.0e-15:
      break
    simd_scale_vec(addr u[0], 1.0 / nu, cint(rows))

    let diff = abs(nu - sigma1)
    sigma1 = nu
    if diff <= 1.0e-12 * (1.0 + sigma1):
      break

  # Canonical Lee-Carter normalization: sum(b_x) = 1, sum(k_t) = 0
  var sumU = 0.0
  for x in 0 ..< rows:
    sumU += u[x]
  if sumU < 0.0:
    sumU = -sumU
    simd_scale_vec(addr u[0], -1.0, cint(rows))
    simd_scale_vec(addr v[0], -1.0, cint(cols))

  var bx = newSeq[float64](rows)
  var kt = newSeq[float64](cols)
  let scaleB = if abs(sumU) > 1.0e-14: 1.0 / sumU else: 1.0
  for x in 0 ..< rows:
    bx[x] = u[x] * scaleB

  var sumK = 0.0
  for t in 0 ..< cols:
    kt[t] = sigma1 * v[t] * sumU
    sumK += kt[t]
  let meanK = sumK / float64(cols)
  for t in 0 ..< cols:
    kt[t] -= meanK

  # Stage 2: Re-estimate k_t by matching observed total deaths per year via Newton-Raphson
  var ktReest = newSeq[float64](cols)
  for t in 0 ..< cols:
    var obsDeaths = 0.0
    for x in 0 ..< rows:
      obsDeaths += ds.exposures[x * cols + t] * exp(ds.logRates[x * cols + t])
    var k = kt[t]
    for nr in 0 ..< 16:
      var predDeaths = 0.0
      var dPred = 0.0
      for x in 0 ..< rows:
        let d = ds.exposures[x * cols + t] * exp(ax[x] + bx[x] * k)
        predDeaths += d
        dPred += bx[x] * d
      let err = predDeaths - obsDeaths
      if abs(err) <= 1.0e-8 * (1.0 + obsDeaths) or abs(dPred) <= 1.0e-14:
        break
      let step = clamp(err / dPred, -10.0, 10.0)
      k -= step
    ktReest[t] = k

  # Random Walk with Drift (ARIMA(0,1,0)) parameter estimation on ktReest
  let drift = (ktReest[cols - 1] - ktReest[0]) / float64(cols - 1)
  var ssDiff = 0.0
  for t in 1 ..< cols:
    let d = (ktReest[t] - ktReest[t - 1]) - drift
    ssDiff += d * d
  let vol = sqrt(ssDiff / float64(cols - 2))
  let explVar = if totalFrobSq > 1.0e-15: (sigma1 * sigma1) / totalFrobSq else: 1.0

  LeeCarterFit(
    ax: ax,
    bx: bx,
    kt: kt,
    ktReest: ktReest,
    sigma1: sigma1,
    explainedVar: explVar,
    drift: drift,
    vol: vol,
    svdIters: iters
  )

proc projectStochasticAnnuity*(
  fit: LeeCarterFit,
  startAgeIdx: int,
  discountRate: float64,
  numSims: int,
  seed: uint64
): AnnuityProjection =
  let maxHor = min(PROJ_YEARS, fit.ax.len - startAgeIdx)
  var pvs = newSeq[float64](numSims)
  var rng = seed

  # Deterministic mean-path curtate/complete life expectancy e_65
  var survDet = 1.0
  var lifeExp = 0.0
  let kLast = fit.ktReest[fit.ktReest.len - 1]
  for s in 0 ..< maxHor:
    let ageIdx = startAgeIdx + s
    let kProj = kLast + fit.drift * float64(s + 1)
    let m = exp(fit.ax[ageIdx] + fit.bx[ageIdx] * kProj)
    let p1 = exp(-m)
    lifeExp += survDet * (0.5 * (1.0 + p1))
    survDet *= p1

  let dfStep = exp(-discountRate)
  var sumPv = 0.0
  var sumPv2 = 0.0

  for sim in 0 ..< numSims:
    var k = kLast
    var surv = 1.0
    var pv = 1.0 # annuity-due initial payment at t=0
    var df = 1.0
    for s in 0 ..< maxHor:
      let eps = nextGaussian(rng)
      k += fit.drift + fit.vol * eps
      let ageIdx = startAgeIdx + s
      let m = exp(clamp(fit.ax[ageIdx] + fit.bx[ageIdx] * k, -14.0, 2.0))
      let p1 = exp(-m)
      surv *= p1
      df *= dfStep
      pv += surv * df
    pvs[sim] = pv
    sumPv += pv
    sumPv2 += pv * pv

  sort(pvs)
  let meanPv = sumPv / float64(numSims)
  let varPv = max(0.0, sumPv2 / float64(numSims) - meanPv * meanPv)
  let idx95 = clamp(int(0.95 * float64(numSims)), 0, numSims - 1)
  let idx99 = clamp(int(0.99 * float64(numSims)), 0, numSims - 1)
  let p95 = pvs[idx95]
  let p99 = pvs[idx99]

  AnnuityProjection(
    lifeExp65: lifeExp,
    meanAnnuity65: meanPv,
    p95Annuity65: p95,
    p99Annuity65: p99,
    stdAnnuity65: sqrt(varPv),
    scrLongevityRatio: (p99 - meanPv) / meanPv
  )
