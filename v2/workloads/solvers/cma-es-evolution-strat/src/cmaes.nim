import linalg
import objectives

type
  CmaResult* = object
    bestFitness*: float64
    initFitness*: float64
    finalSigma*: float64
    condNumber*: float64
    eigenSweeps*: int
    evals*: int
    bestX*: seq[float64]

proc runCmaEs*(prob: var ObjectiveProblem, popBoost: int, seed: uint64): CmaResult =
  let n = prob.dim
  let nf = float64(n)
  let lam = max(4 + int(3.0 * c_log(nf)), popBoost)
  let mu = lam div 2

  var weights = newSeq[float64](mu)
  var sumW = 0.0
  for i in 0 ..< mu:
    let w = c_log(float64(mu) + 0.5) - c_log(float64(i + 1))
    weights[i] = w
    sumW += w
  var sumW2 = 0.0
  for i in 0 ..< mu:
    weights[i] /= sumW
    sumW2 += weights[i] * weights[i]
  let muEff = 1.0 / sumW2

  # Step-size control & covariance adaptation learning rates
  let cSigma = (muEff + 2.0) / (nf + muEff + 5.0)
  let dSigma = 1.0 + 2.0 * max(0.0, c_sqrt((muEff - 1.0) / (nf + 1.0)) - 1.0) + cSigma
  let cC = (4.0 + muEff / nf) / (nf + 4.0 + 2.0 * muEff / nf)
  let c1 = 2.0 / ((nf + 1.3) * (nf + 1.3) + muEff)
  let cMu = min(1.0 - c1, 2.0 * (muEff - 2.0 + 1.0 / muEff) / ((nf + 2.0) * (nf + 2.0) + muEff))
  let chiN = c_sqrt(nf) * (1.0 - 1.0 / (4.0 * nf) + 1.0 / (21.0 * nf * nf))

  var mean = prob.initCenter
  var sigma = prob.initSigma
  var pSigma = newSeq[float64](n)
  var pC = newSeq[float64](n)
  var C = newSeq[float64](n * n)
  var B = newSeq[float64](n * n)
  var invSqrtC = newSeq[float64](n * n)
  var D = newSeq[float64](n)
  for i in 0 ..< n:
    C[i * n + i] = 1.0
    B[i * n + i] = 1.0
    invSqrtC[i * n + i] = 1.0
    D[i] = 1.0

  let initFit = evaluate(prob, mean)
  var bestFit = initFit
  var bestX = mean
  var evals = 1
  var totalSweeps = 0
  var rng = seed

  # Population buffers
  var zPop = newSeq[float64](lam * n)
  var yPop = newSeq[float64](lam * n)
  var xPop = newSeq[float64](lam * n)
  var fitness = newSeq[float64](lam)
  var order = newSeq[int](lam)

  var dz = newSeq[float64](n)
  var yVec = newSeq[float64](n)
  var xVec = newSeq[float64](n)
  var meanOld = newSeq[float64](n)
  var yW = newSeq[float64](n)
  var invCYw = newSeq[float64](n)

  let eigenInterval = max(1, int(1.0 / ((c1 + cMu) * nf * 10.0)))

  for gen in 0 ..< prob.maxGens:
    # 1. Sample offspring: z ~ N(0, I), y = B * (D * z), x = mean + sigma * y
    for k in 0 ..< lam:
      for i in 0 ..< n:
        let z = randGaussian(rng)
        zPop[k * n + i] = z
        dz[i] = D[i] * z
      simdMatvec(addr B[0], addr dz[0], addr yVec[0], cint(n))
      for i in 0 ..< n:
        yPop[k * n + i] = yVec[i]
        let xv = mean[i] + sigma * yVec[i]
        xPop[k * n + i] = xv
        xVec[i] = xv
      let f = evaluate(prob, xVec)
      fitness[k] = f
      order[k] = k
      inc evals
      if f < bestFit:
        bestFit = f
        bestX = xVec

    # 2. Sort indices by fitness ascending
    for i in 1 ..< lam:
      let key = order[i]
      let kf = fitness[key]
      var j = i - 1
      while j >= 0 and fitness[order[j]] > kf:
        order[j + 1] = order[j]
        dec j
      order[j + 1] = key

    # 3. Weighted recombination of top mu offspring
    meanOld = mean
    for i in 0 ..< n: mean[i] = 0.0
    for m in 0 ..< mu:
      let idx = order[m]
      let w = weights[m]
      for i in 0 ..< n:
        mean[i] += w * xPop[idx * n + i]

    for i in 0 ..< n:
      yW[i] = (mean[i] - meanOld[i]) / sigma

    # 4. Update cumulative step-size path p_sigma
    simdMatvec(addr invSqrtC[0], addr yW[0], addr invCYw[0], cint(n))
    let csFactor = c_sqrt(cSigma * (2.0 - cSigma) * muEff)
    for i in 0 ..< n:
      pSigma[i] = (1.0 - cSigma) * pSigma[i] + csFactor * invCYw[i]

    let psNorm = c_sqrt(simdDot(addr pSigma[0], addr pSigma[0], cint(n)))
    let genNorm = c_sqrt(1.0 - c_pow(1.0 - cSigma, 2.0 * float64(gen + 1)))
    let hSigma = if (psNorm / genNorm) < (1.4 + 2.0 / (nf + 1.0)) * chiN: 1.0 else: 0.0

    # 5. Update evolution path p_c
    let ccFactor = hSigma * c_sqrt(cC * (2.0 - cC) * muEff)
    for i in 0 ..< n:
      pC[i] = (1.0 - cC) * pC[i] + ccFactor * yW[i]

    # 6. Rank-1 + Rank-mu covariance matrix adaptation using SIMD outer products
    let deltaH = (1.0 - hSigma) * cC * (2.0 - cC)
    let decay = (1.0 - c1 - cMu) + c1 * deltaH
    simdScaleMat(addr C[0], decay, cint(n * n))
    simdOuterAccum(addr C[0], addr pC[0], c1, cint(n))
    for m in 0 ..< mu:
      let idx = order[m]
      simdOuterAccum(addr C[0], addr yPop[idx * n], cMu * weights[m], cint(n))

    # 7. Step-size update
    sigma *= c_exp((cSigma / dSigma) * (psNorm / chiN - 1.0))
    if sigma > 1e6: sigma = 1e6
    if sigma < 1e-12: sigma = 1e-12

    # 8. Periodic Jacobi eigendecomposition
    if ((gen + 1) mod eigenInterval == 0) or (gen + 1 == prob.maxGens):
      totalSweeps += jacobiEigenSym(C, B, D, invSqrtC, n)

  var minD = D[0]
  var maxD = D[0]
  for i in 1 ..< n:
    if D[i] < minD: minD = D[i]
    if D[i] > maxD: maxD = D[i]

  CmaResult(
    bestFitness: bestFit,
    initFitness: initFit,
    finalSigma: sigma,
    condNumber: (maxD / minD) * (maxD / minD),
    eigenSweeps: totalSweeps,
    evals: evals,
    bestX: bestX
  )
