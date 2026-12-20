{.push checks: off.}

import math_det
import knn_graph

type
  UmapParams* = object
    nNeighbors*: int
    minDist*: float64
    spread*: float64
    nEpochs*: int
    learningRate*: float64
    repulsionStrength*: float64
    negativeSampleRate*: int

  UmapResult* = object
    embedding*: seq[float64]     # nPoints * 2
    a*: float64
    b*: float64
    knnPreservation*: float64
    clusterSeparation*: float64

proc findAbParams*(spread, minDist: float64): tuple[a: float64, b: float64] =
  # Fit (1 + a * x^(2b))^-1 to UMAP target curve via damped Gauss-Newton
  const N_SAMPLES = 96
  var xs: array[N_SAMPLES, float64]
  var ys: array[N_SAMPLES, float64]
  for i in 0 ..< N_SAMPLES:
    let x = 3.0 * spread * float64(i + 1) / float64(N_SAMPLES)
    xs[i] = x
    if x < minDist:
      ys[i] = 1.0
    else:
      ys[i] = expDet(-(x - minDist) / spread)

  var a = 1.5
  var b = 0.9
  for _ in 0 ..< 40:
    var g00 = 1e-6
    var g01 = 0.0
    var g11 = 1e-6
    var r0 = 0.0
    var r1 = 0.0
    for i in 0 ..< N_SAMPLES:
      let x = xs[i]
      let lx = logDet(x)
      let x2b = powDet(x, 2.0 * b)
      let denom = 1.0 + a * x2b
      let pred = 1.0 / denom
      let err = ys[i] - pred
      let da = -x2b / (denom * denom)
      let db = -(2.0 * a * x2b * lx) / (denom * denom)
      g00 += da * da
      g01 += da * db
      g11 += db * db
      r0 += da * err
      r1 += db * err

    let det = g00 * g11 - g01 * g01
    if fabsDet(det) < 1e-18:
      break
    let stepA = (r0 * g11 - r1 * g01) / det
    let stepB = (g00 * r1 - g01 * r0) / det
    a = clampDet(a + 0.6 * stepA, 0.05, 50.0)
    b = clampDet(b + 0.6 * stepB, 0.1, 5.0)
    if fabsDet(stepA) + fabsDet(stepB) < 1e-7:
      break

  (a, b)

proc initSpectral2D*(ds: PointDataset, seed: uint64): seq[float64] =
  # Deterministic PCA-like top-2 projection via deflated power iteration on D x D covariance
  let n = ds.nPoints
  let dim = ds.dim
  result = newSeq[float64](n * 2)

  var mean = newSeq[float64](dim)
  for i in 0 ..< n:
    for d in 0 ..< dim:
      mean[d] += ds.data[i * dim + d]
  for d in 0 ..< dim:
    mean[d] /= float64(n)

  var cov = newSeq[float64](dim * dim)
  for i in 0 ..< n:
    for a in 0 ..< dim:
      let va = ds.data[i * dim + a] - mean[a]
      for b in 0 ..< dim:
        cov[a * dim + b] += va * (ds.data[i * dim + b] - mean[b])
  for k in 0 ..< dim * dim:
    cov[k] /= float64(n)

  var rng = seed
  var basis = newSeq[float64](2 * dim)
  for comp in 0 ..< 2:
    var v = newSeq[float64](dim)
    for d in 0 ..< dim:
      v[d] = uniform01(rng) - 0.5
    for _ in 0 ..< 24:
      var w = newSeq[float64](dim)
      for a in 0 ..< dim:
        var s = 0.0
        for b in 0 ..< dim:
          s += cov[a * dim + b] * v[b]
        w[a] = s
      if comp == 1:
        var dot0 = 0.0
        for d in 0 ..< dim:
          dot0 += w[d] * basis[d]
        for d in 0 ..< dim:
          w[d] -= dot0 * basis[d]
      var norm = 0.0
      for d in 0 ..< dim:
        norm += w[d] * w[d]
      norm = sqrtDet(norm)
      if norm < 1e-12: norm = 1e-12
      for d in 0 ..< dim:
        v[d] = w[d] / norm
    for d in 0 ..< dim:
      basis[comp * dim + d] = v[d]

  var maxAbs = 1e-6
  for i in 0 ..< n:
    for comp in 0 ..< 2:
      var s = 0.0
      for d in 0 ..< dim:
        s += (ds.data[i * dim + d] - mean[d]) * basis[comp * dim + d]
      result[i * 2 + comp] = s
      let av = fabsDet(s)
      if av > maxAbs: maxAbs = av

  # Scale into [-10, 10] with deterministic jitter
  let scale = 10.0 / maxAbs
  for i in 0 ..< n * 2:
    result[i] = result[i] * scale + 0.01 * (uniform01(rng) - 0.5)

proc optimizeLayout*(fss: FuzzySimplicialSet, initEmb: seq[float64], params: UmapParams,
                     a, b: float64, seed: uint64): seq[float64] =
  var emb = initEmb
  let n = fss.nPoints
  let m = fss.edges.len
  if m == 0:
    return emb

  var maxW = 0.0
  for e in 0 ..< m:
    if fss.edges[e].weight > maxW:
      maxW = fss.edges[e].weight

  var epochsPerSample = newSeq[float64](m)
  var epochOfNextSample = newSeq[float64](m)
  var epochOfNextNeg = newSeq[float64](m)
  let negRate = float64(params.negativeSampleRate)

  for e in 0 ..< m:
    let w = fss.edges[e].weight
    let eps = if w > 0.0: maxW / w else: -1.0
    epochsPerSample[e] = eps
    epochOfNextSample[e] = eps
    epochOfNextNeg[e] = if eps > 0.0: eps / negRate else: -1.0

  var rng = seed
  let nEpochs = params.nEpochs
  let bM1 = b - 1.0

  for epoch in 0 ..< nEpochs:
    let alpha = params.learningRate * (1.0 - float64(epoch) / float64(nEpochs))
    let fEpoch = float64(epoch)

    for e in 0 ..< m:
      if epochOfNextSample[e] > fEpoch:
        continue

      let j = int(fss.edges[e].src)
      let k = int(fss.edges[e].dst)
      let xj0 = emb[j * 2 + 0]
      let xj1 = emb[j * 2 + 1]
      let dx = xj0 - emb[k * 2 + 0]
      let dy = xj1 - emb[k * 2 + 1]
      let distSq = dx * dx + dy * dy

      var gradCoeff = 0.0
      if distSq > 0.0:
        let powD = powDet(distSq, bM1)
        gradCoeff = (-2.0 * a * b * powD) / (a * powD * distSq + 1.0)

      let gx = clampDet(gradCoeff * dx, -4.0, 4.0) * alpha
      let gy = clampDet(gradCoeff * dy, -4.0, 4.0) * alpha
      emb[j * 2 + 0] += gx
      emb[j * 2 + 1] += gy

      epochOfNextSample[e] += epochsPerSample[e]

      let epsNeg = epochsPerSample[e] / negRate
      var nNeg = int((fEpoch - epochOfNextNeg[e]) / epsNeg)
      if nNeg < 0: nNeg = 0
      if nNeg > 8: nNeg = 8

      for _ in 0 ..< nNeg:
        let negK = int(splitmix64(rng) mod uint64(n))
        if negK == j:
          continue
        let ndx = emb[j * 2 + 0] - emb[negK * 2 + 0]
        let ndy = emb[j * 2 + 1] - emb[negK * 2 + 1]
        let nd2 = ndx * ndx + ndy * ndy
        var nGrad = 0.0
        if nd2 > 0.0:
          let npow = powDet(nd2, b)
          nGrad = (2.0 * params.repulsionStrength * b) / ((0.001 + nd2) * (a * npow + 1.0))
        else:
          nGrad = 4.0
        emb[j * 2 + 0] += clampDet(nGrad * ndx, -4.0, 4.0) * alpha
        emb[j * 2 + 1] += clampDet(nGrad * ndy, -4.0, 4.0) * alpha

      epochOfNextNeg[e] += float64(nNeg) * epsNeg

  emb

proc computeQualityMetrics*(ds: PointDataset, fss: FuzzySimplicialSet, emb: seq[float64]): tuple[knnPres: float64, sep: float64] =
  let n = ds.nPoints
  let k = fss.kNeighbors

  # Compute 2D k-NN overlap with high-dimensional k-NN
  var embDs = PointDataset(nPoints: n, dim: 2, data: emb, labels: ds.labels)
  var embIdx: seq[int32]
  var embDist: seq[float64]
  computeExactKnn(embDs, k, embIdx, embDist)

  var hits = 0
  let total = n * (k - 1)
  for i in 0 ..< n:
    let base = i * k
    for m in 1 ..< k:
      let target = fss.knnIndices[base + m]
      for m2 in 1 ..< k:
        if embIdx[base + m2] == target:
          inc hits
          break
  let knnPres = float64(hits) / float64(total)

  # Compute intra-label vs inter-label average squared distance ratio
  var intraSum = 0.0
  var intraCnt = 0
  var interSum = 0.0
  var interCnt = 0
  for i in 0 ..< n:
    for j in (i + 1) ..< n:
      let dx = emb[i * 2 + 0] - emb[j * 2 + 0]
      let dy = emb[i * 2 + 1] - emb[j * 2 + 1]
      let d = sqrtDet(dx * dx + dy * dy)
      if ds.labels[i] == ds.labels[j]:
        intraSum += d
        inc intraCnt
      else:
        interSum += d
        inc interCnt

  let intraMean = if intraCnt > 0: intraSum / float64(intraCnt) else: 1.0
  let interMean = if interCnt > 0: interSum / float64(interCnt) else: 1.0
  let sep = interMean / (intraMean + 1e-9)
  (knnPres, sep)

proc runUmapPipeline*(ds: PointDataset, params: UmapParams, seed: uint64): UmapResult =
  let (a, b) = findAbParams(params.spread, params.minDist)
  let fss = buildFuzzySimplicialSet(ds, params.nNeighbors, 1.0)
  let initEmb = initSpectral2D(ds, seed xor 0xA5A5A5A5A5A5A5A5'u64)
  let emb = optimizeLayout(fss, initEmb, params, a, b, seed)
  let (pres, sep) = computeQualityMetrics(ds, fss, emb)
  UmapResult(embedding: emb, a: a, b: b, knnPreservation: pres, clusterSeparation: sep)
