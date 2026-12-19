# ============================================================================
# WGBS Beta-Binomial Dispersion & Empirical-Bayes Methylation Likelihood Model
# ============================================================================

{.emit: """
#include <stdint.h>
#include <math.h>
#include "glorp_shim.h"
#include "xxhash.h"
""".}

proc glorp_heap_reset*() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}
proc c_exp*(x: float64): float64 {.importc: "exp", cdecl.}
proc c_log*(x: float64): float64 {.importc: "log", cdecl.}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", cdecl.}
proc sat_f64_to_i32*(v: float64): int32 {.importc: "sat_f64_to_i32", cdecl.}

const
  N_CPG* = 960
  N_REPS* = 4

type
  CpgSite* = object
    pos*: int32
    mCase*: array[N_REPS, int32]
    nCase*: array[N_REPS, int32]
    mCtrl*: array[N_REPS, int32]
    nCtrl*: array[N_REPS, int32]
    muCase*: float64
    muCtrl*: float64
    phiShrunk*: float64
    waldStat*: float64
    smoothedZ*: float64
    isDmrTruth*: bool

proc splitmix64*(state: var uint64): uint64 =
  state = state + 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc randU01(rng: var uint64): float64 =
  float64(splitmix64(rng) shr 11) * (1.0 / 9007199254740992.0)

proc randNorm(rng: var uint64): float64 =
  let u1 = float64((splitmix64(rng) shr 11) + 1'u64) * (1.0 / 9007199254740993.0)
  let u2 = randU01(rng)
  c_sqrt(-2.0 * c_log(u1)) * (if (splitmix64(rng) and 1'u64) == 0'u64: 1.0 else: -1.0) * (if u2 < 0.5: 0.8 else: 1.1)

proc sampleBinomial(n: int32, p: float64, rng: var uint64): int32 =
  var hits: int32 = 0
  for i in 0 ..< n:
    if randU01(rng) < p:
      inc hits
  hits

# Deterministic Stirling-series log-Gamma(x) for Beta-Binomial log-likelihood
proc lgammaApprox*(x: float64): float64 =
  var v = x
  var acc = 0.0
  while v < 7.0:
    acc -= c_log(v)
    v += 1.0
  let inv = 1.0 / v
  let inv2 = inv * inv
  let ser = inv * (1.0 / 12.0 - inv2 * (1.0 / 360.0 - inv2 * (1.0 / 1260.0)))
  acc + (v - 0.5) * c_log(v) - v + 0.9189385332046727 + ser

proc betaBinomLogLik*(mVec, nVec: array[N_REPS, int32], mu, phi: float64): float64 =
  let clampedMu = if mu < 0.005: 0.005 elif mu > 0.995: 0.995 else: mu
  let clampedPhi = if phi < 0.002: 0.002 elif phi > 0.85: 0.85 else: phi
  let tau = (1.0 - clampedPhi) / clampedPhi
  let a = clampedMu * tau
  let b = (1.0 - clampedMu) * tau
  let lgA = lgammaApprox(a)
  let lgB = lgammaApprox(b)
  let lgAB = lgammaApprox(a + b)

  var ll = 0.0
  for r in 0 ..< N_REPS:
    let n = float64(nVec[r])
    if n <= 0.0:
      continue
    let m = float64(mVec[r])
    ll += lgammaApprox(m + a) + lgammaApprox(n - m + b) - lgammaApprox(n + a + b) - (lgA + lgB - lgAB)
  ll

proc synthesizeWgbsSites*(rng: var uint64): seq[CpgSite] =
  result = newSeq[CpgSite](N_CPG)
  var genoPos: int32 = 10000

  for i in 0 ..< N_CPG:
    genoPos += 35 + int32(splitmix64(rng) mod 85'u64)
    result[i].pos = genoPos

    # Baseline methylation profile (CpG islands low ~0.12, open sea high ~0.78)
    let isIsland = (i mod 180) >= 20 and (i mod 180) <= 55
    var baseMu = if isIsland: 0.14 else: 0.76
    baseMu += 0.04 * (randU01(rng) - 0.5)

    var delta = 0.0
    var dmrFlag = false
    # Plant 6 crisp DMRs (hyper-methylated in islands, hypo-methylated in shores/open-sea)
    if i >= 65 and i < 105:
      delta = 0.45; dmrFlag = true
    elif i >= 210 and i < 248:
      delta = -0.42; dmrFlag = true
    elif i >= 380 and i < 425:
      delta = 0.48; dmrFlag = true
    elif i >= 540 and i < 580:
      delta = -0.44; dmrFlag = true
    elif i >= 710 and i < 755:
      delta = 0.40; dmrFlag = true
    elif i >= 845 and i < 885:
      delta = -0.46; dmrFlag = true

    result[i].isDmrTruth = dmrFlag

    # Plant two zero-coverage bisulfite dropout regions (i in 305..320 and 640..655)
    let isDropout = (i >= 305 and i < 320) or (i >= 640 and i < 655)

    let pCtrlMean = baseMu
    let pCaseMean =
      if baseMu + delta < 0.03: 0.03
      elif baseMu + delta > 0.97: 0.97
      else: baseMu + delta

    for r in 0 ..< N_REPS:
      if isDropout:
        result[i].nCase[r] = 0
        result[i].mCase[r] = 0
        result[i].nCtrl[r] = 0
        result[i].mCtrl[r] = 0
      else:
        let nc = 16'i32 + int32(splitmix64(rng) mod 26'u64)
        let nt = 16'i32 + int32(splitmix64(rng) mod 26'u64)
        # Beta-binomial overdispersion via per-replicate logit/normal perturbation
        let epsC = 0.055 * randNorm(rng)
        let epsT = 0.055 * randNorm(rng)
        let pc = if pCaseMean + epsC < 0.01: 0.01 elif pCaseMean + epsC > 0.99: 0.99 else: pCaseMean + epsC
        let pt = if pCtrlMean + epsT < 0.01: 0.01 elif pCtrlMean + epsT > 0.99: 0.99 else: pCtrlMean + epsT
        result[i].nCase[r] = nc
        result[i].mCase[r] = sampleBinomial(nc, pc, rng)
        result[i].nCtrl[r] = nt
        result[i].mCtrl[r] = sampleBinomial(nt, pt, rng)

proc fitBetaBinomialSites*(sites: var seq[CpgSite]) =
  let n = sites.len
  var rawPhis = newSeq[float64](n)
  var phiSum = 0.0
  var phiCnt = 0

  # Step 1: Per-CpG weighted mean & method-of-moments overdispersion estimate
  for i in 0 ..< n:
    var sc = 0.0; var ncTot = 0.0
    var st = 0.0; var ntTot = 0.0
    for r in 0 ..< N_REPS:
      sc += float64(sites[i].mCase[r])
      ncTot += float64(sites[i].nCase[r])
      st += float64(sites[i].mCtrl[r])
      ntTot += float64(sites[i].nCtrl[r])

    if ncTot <= 0.0 or ntTot <= 0.0:
      sites[i].muCase = 0.5
      sites[i].muCtrl = 0.5
      rawPhis[i] = 0.05
      continue

    let mc = sc / ncTot
    let mt = st / ntTot
    sites[i].muCase = mc
    sites[i].muCtrl = mt

    # Pooled within-group Pearson chi-square dispersion estimator
    var pearson = 0.0
    var df = 0.0
    for r in 0 ..< N_REPS:
      let nf = float64(sites[i].nCase[r])
      if nf > 1.0:
        let v = nf * mc * (1.0 - mc) + 1e-4
        let d = float64(sites[i].mCase[r]) - nf * mc
        pearson += (d * d) / v
        df += 1.0
      let nt = float64(sites[i].nCtrl[r])
      if nt > 1.0:
        let v = nt * mt * (1.0 - mt) + 1e-4
        let d = float64(sites[i].mCtrl[r]) - nt * mt
        pearson += (d * d) / v
        df += 1.0

    var phiEst = 0.04
    if df > 2.0:
      let ratio = pearson / (df - 2.0)
      let avgN = (ncTot + ntTot) / (2.0 * float64(N_REPS))
      phiEst = (ratio - 1.0) / (avgN - 1.0)
      if phiEst < 0.005: phiEst = 0.005
      if phiEst > 0.45: phiEst = 0.45
      phiSum += phiEst
      inc phiCnt
    rawPhis[i] = phiEst

  let priorPhi = if phiCnt > 0: phiSum / float64(phiCnt) else: 0.05

  # Step 2: Empirical-Bayes shrinkage toward genome-wide prior + Beta-Binomial LRT/Wald stat
  for i in 0 ..< n:
    let phi = 0.65 * rawPhis[i] + 0.35 * priorPhi
    sites[i].phiShrunk = phi

    var ncTot = 0.0; var ntTot = 0.0
    var sc = 0.0; var st = 0.0
    for r in 0 ..< N_REPS:
      sc += float64(sites[i].mCase[r]); ncTot += float64(sites[i].nCase[r])
      st += float64(sites[i].mCtrl[r]); ntTot += float64(sites[i].nCtrl[r])

    if ncTot <= 0.0 or ntTot <= 0.0:
      sites[i].waldStat = 0.0
      continue

    let muPool = (sc + st) / (ncTot + ntTot)
    let llAlt = betaBinomLogLik(sites[i].mCase, sites[i].nCase, sites[i].muCase, phi) +
                betaBinomLogLik(sites[i].mCtrl, sites[i].nCtrl, sites[i].muCtrl, phi)
    let llNull = betaBinomLogLik(sites[i].mCase, sites[i].nCase, muPool, phi) +
                 betaBinomLogLik(sites[i].mCtrl, sites[i].nCtrl, muPool, phi)
    var lrt = 2.0 * (llAlt - llNull)
    if lrt < 0.0: lrt = 0.0
    let sgn = if sites[i].muCase >= sites[i].muCtrl: 1.0 else: -1.0
    sites[i].waldStat = sgn * c_sqrt(lrt)

  # Step 3: Gaussian genomic kernel smoothing of signed Wald z-scores (bandwidth 350 bp)
  let bw = 350.0
  for i in 0 ..< n:
    var ncTot = 0.0
    for r in 0 ..< N_REPS: ncTot += float64(sites[i].nCase[r])
    if ncTot <= 0.0:
      sites[i].smoothedZ = 0.0
      continue

    var wSum = 0.0
    var wzSum = 0.0
    let posI = float64(sites[i].pos)
    var j = i - 8
    if j < 0: j = 0
    var jEnd = i + 8
    if jEnd >= n: jEnd = n - 1
    while j <= jEnd:
      var nj = 0.0
      for r in 0 ..< N_REPS: nj += float64(sites[j].nCase[r])
      if nj > 0.0:
        let d = (float64(sites[j].pos) - posI) / bw
        let w = c_exp(-0.5 * d * d)
        wSum += w
        wzSum += w * sites[j].waldStat
      inc j
    sites[i].smoothedZ = if wSum > 0.0: wzSum / wSum else: 0.0
