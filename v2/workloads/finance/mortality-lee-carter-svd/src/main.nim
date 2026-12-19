import std/math
import lee_carter

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quant(x: float64, scale: float64): uint64 {.inline.} =
  let s = clamp(x * scale, -9.0e17, 9.0e17)
  uint64(int64(if s >= 0.0: s + 0.5 else: s - 0.5))

proc verifyKat(): bool =
  # 1. Exact rank-1 noiseless Lee-Carter matrix: ln(m_{x,t}) = a_x* + b_x* * k_t*
  var ds = MortalityDataset(
    ages: 24,
    years: 20,
    logRates: newSeq[float64](24 * 20),
    exposures: newSeq[float64](24 * 20)
  )
  var aTrue = newSeq[float64](24)
  var bTrue = newSeq[float64](24)
  var kTrue = newSeq[float64](20)

  var sumB = 0.0
  for x in 0 ..< 24:
    aTrue[x] = -6.5 + 0.08 * float64(x)
    bTrue[x] = 1.0 + 0.4 * sin(float64(x) * 0.2)
    sumB += bTrue[x]
  for x in 0 ..< 24:
    bTrue[x] /= sumB

  var sumK = 0.0
  for t in 0 ..< 20:
    kTrue[t] = -1.6 * float64(t) + 0.4 * cos(float64(t) * 0.3)
    sumK += kTrue[t]
  let meanK = sumK / 20.0
  for t in 0 ..< 20:
    kTrue[t] -= meanK

  for x in 0 ..< 24:
    for t in 0 ..< 20:
      ds.logRates[x * 20 + t] = aTrue[x] + bTrue[x] * kTrue[t]
      ds.exposures[x * 20 + t] = 10000.0

  let fit = fitLeeCarter(ds)

  var bSumCheck = 0.0
  for x in 0 ..< 24:
    bSumCheck += fit.bx[x]
    if abs(fit.ax[x] - aTrue[x]) > 1.0e-10: return false
    if abs(fit.bx[x] - bTrue[x]) > 1.0e-8: return false
  if abs(bSumCheck - 1.0) > 1.0e-10: return false

  var kSumCheck = 0.0
  for t in 0 ..< 20:
    kSumCheck += fit.kt[t]
    if abs(fit.kt[t] - kTrue[t]) > 1.0e-7: return false
  if abs(kSumCheck) > 1.0e-10: return false
  if fit.explainedVar < 0.99999: return false

  true

proc runPipeline(): uint64 =
  if not verifyKat():
    return 0xDEAD0001'u64

  # 4 insured mortality cohorts: Male Std, Female Std, Pensioner Annuitant, Smoker Substandard
  let maleDs = generateCohortMortality(-9.25, 0.086, 0.00028, -1.15, 0x4D414C45_2026'u64)
  let femDs = generateCohortMortality(-9.68, 0.085, 0.00018, -1.22, 0x46454D41_2026'u64)
  let annDs = generateCohortMortality(-9.82, 0.084, 0.00014, -1.30, 0x414E4E55_2026'u64)
  let smkDs = generateCohortMortality(-8.75, 0.088, 0.00045, -0.95, 0x534D4F4B_2026'u64)

  let datasets = [maleDs, femDs, annDs, smkDs]
  var h = 14695981039346656037'u64

  var lifeExps: array[4, float64]
  for i in 0 ..< 4:
    let fit = fitLeeCarter(datasets[i])
    if fit.explainedVar < 0.90:
      return 0xDEAD0002'u64 + uint64(i)

    # Start age = 65 -> index 65 - 20 = 45; discount rate = 3.5%; 384 stochastic trajectories
    let proj = projectStochasticAnnuity(fit, 45, 0.035, 384, 0x4C454543_0001'u64 + uint64(i) * 997'u64)
    if proj.p95Annuity65 <= proj.meanAnnuity65 or proj.p99Annuity65 < proj.p95Annuity65:
      return 0xDEAD0010'u64 + uint64(i)
    lifeExps[i] = proj.lifeExp65

    h = fnv1a64(h, uint64(fit.svdIters))
    h = fnv1a64(h, quant(fit.sigma1, 10000.0))
    h = fnv1a64(h, quant(fit.explainedVar, 1000000.0))
    h = fnv1a64(h, quant(fit.drift, 100000.0))
    h = fnv1a64(h, quant(fit.vol, 100000.0))
    h = fnv1a64(h, quant(proj.lifeExp65, 10000.0))
    h = fnv1a64(h, quant(proj.meanAnnuity65, 10000.0))
    h = fnv1a64(h, quant(proj.p95Annuity65, 10000.0))
    h = fnv1a64(h, quant(proj.p99Annuity65, 10000.0))
    h = fnv1a64(h, quant(proj.scrLongevityRatio, 100000.0))

    for x in 0 ..< NUM_AGES:
      if (x and 3) == 0:
        h = fnv1a64(h, quant(fit.ax[x], 10000.0))
        h = fnv1a64(h, quant(fit.bx[x], 100000.0))

  # Female & Annuitant life expectancy at 65 must exceed Male, which must exceed Smoker
  if lifeExps[1] <= lifeExps[0] or lifeExps[0] <= lifeExps[3]:
    return 0xDEAD0020'u64

  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  runPipeline()
