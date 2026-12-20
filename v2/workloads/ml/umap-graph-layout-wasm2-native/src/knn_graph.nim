{.push checks: off.}

import math_det

const
  SMOOTH_K_TOLERANCE = 1e-5
  MIN_K_DIST_SCALE = 1e-3

type
  PointDataset* = object
    nPoints*: int
    dim*: int
    data*: seq[float64]     # nPoints * dim
    labels*: seq[int32]     # cluster / segment id

  FuzzyEdge* = object
    src*: int32
    dst*: int32
    weight*: float64

  FuzzySimplicialSet* = object
    nPoints*: int
    kNeighbors*: int
    knnIndices*: seq[int32] # nPoints * kNeighbors
    knnDists*: seq[float64] # nPoints * kNeighbors
    sigmas*: seq[float64]
    rhos*: seq[float64]
    edges*: seq[FuzzyEdge]

proc generateClusterBlobs*(nPerCluster, nClusters, dim: int, seed: uint64): PointDataset =
  var rng = seed
  let n = nPerCluster * nClusters
  result.nPoints = n
  result.dim = dim
  result.data = newSeq[float64](n * dim)
  result.labels = newSeq[int32](n)

  # Well-separated cluster centers in R^dim
  var centers = newSeq[float64](nClusters * dim)
  for c in 0 ..< nClusters:
    for d in 0 ..< dim:
      let angle = float64(c) * 1.17 + float64(d) * 0.79
      let u = uniform01(rng) - 0.5
      centers[c * dim + d] = 4.2 * sinDet(angle) + 2.5 * u

  for c in 0 ..< nClusters:
    for p in 0 ..< nPerCluster:
      let idx = c * nPerCluster + p
      result.labels[idx] = int32(c)
      for d in 0 ..< dim:
        # Box-Muller-like sum of uniforms (Irwin-Hall) for fast deterministic Gaussian-like noise
        var g = 0.0
        for _ in 0 ..< 6:
          g += uniform01(rng) - 0.5
        result.data[idx * dim + d] = centers[c * dim + d] + 0.55 * g

proc generateSwissRoll*(nPoints: int, seed: uint64): PointDataset =
  var rng = seed
  result.nPoints = nPoints
  result.dim = 3
  result.data = newSeq[float64](nPoints * 3)
  result.labels = newSeq[int32](nPoints)

  for i in 0 ..< nPoints:
    let frac = float64(i) / float64(nPoints)
    let t = 1.5 * PI * (1.0 + 2.0 * frac + 0.04 * (uniform01(rng) - 0.5))
    let height = 10.0 * uniform01(rng)
    let noise0 = 0.08 * (uniform01(rng) - 0.5)
    let noise1 = 0.08 * (uniform01(rng) - 0.5)
    let noise2 = 0.08 * (uniform01(rng) - 0.5)
    result.data[i * 3 + 0] = t * cosDet(t) * 0.25 + noise0
    result.data[i * 3 + 1] = height * 0.25 + noise1
    result.data[i * 3 + 2] = t * sinDet(t) * 0.25 + noise2
    result.labels[i] = int32(frac * 4.0)

proc computeExactKnn*(ds: PointDataset, k: int, knnIdx: var seq[int32], knnDist: var seq[float64]) =
  let n = ds.nPoints
  let dim = ds.dim
  knnIdx = newSeq[int32](n * k)
  knnDist = newSeq[float64](n * k)

  var bestIdx = newSeq[int32](k)
  var bestD2 = newSeq[float64](k)

  for i in 0 ..< n:
    for m in 0 ..< k:
      bestIdx[m] = -1
      bestD2[m] = 1e30

    let baseI = i * dim
    for j in 0 ..< n:
      var d2 = 0.0
      if i == j:
        d2 = 0.0
      else:
        let baseJ = j * dim
        for d in 0 ..< dim:
          let diff = ds.data[baseI + d] - ds.data[baseJ + d]
          d2 += diff * diff

      if d2 < bestD2[k - 1]:
        var pos = k - 1
        while pos > 0 and d2 < bestD2[pos - 1]:
          bestD2[pos] = bestD2[pos - 1]
          bestIdx[pos] = bestIdx[pos - 1]
          dec pos
        bestD2[pos] = d2
        bestIdx[pos] = int32(j)

    let outBase = i * k
    for m in 0 ..< k:
      knnIdx[outBase + m] = bestIdx[m]
      knnDist[outBase + m] = sqrtDet(bestD2[m])

proc smoothKnnDist*(knnDists: seq[float64], nPoints, k: int, localConnectivity: float64,
                    sigmas: var seq[float64], rhos: var seq[float64]) =
  let target = logDet(float64(k)) / LN2
  sigmas = newSeq[float64](nPoints)
  rhos = newSeq[float64](nPoints)

  for i in 0 ..< nPoints:
    let base = i * k
    var nonZeroCount = 0
    var firstNonZero = 0.0
    var meanDist = 0.0
    for m in 0 ..< k:
      let d = knnDists[base + m]
      meanDist += d
      if d > 0.0:
        if nonZeroCount == 0:
          firstNonZero = d
        inc nonZeroCount
    meanDist /= float64(k)

    # rho_i: distance to nearest non-zero neighbor (local_connectivity = 1.0)
    var rho = 0.0
    if nonZeroCount > 0:
      if localConnectivity <= 1.0:
        rho = firstNonZero * localConnectivity
      else:
        rho = firstNonZero
    rhos[i] = rho

    # Binary search for sigma_i so sum(exp(-(d - rho)/sigma)) == log2(k)
    var lo = 0.0
    var hi = 1e12
    var mid = 1.0

    for _ in 0 ..< 48:
      var psum = 0.0
      for m in 1 ..< k:
        let d = knnDists[base + m] - rho
        if d > 0.0:
          psum += expDet(-d / mid)
        else:
          psum += 1.0
      if fabsDet(psum - target) < SMOOTH_K_TOLERANCE:
        break
      if psum > target:
        hi = mid
        mid = 0.5 * (lo + hi)
      else:
        lo = mid
        if hi >= 1e11:
          mid *= 2.0
        else:
          mid = 0.5 * (lo + hi)

    if rho > 0.0:
      if mid < MIN_K_DIST_SCALE * meanDist:
        mid = MIN_K_DIST_SCALE * meanDist
    sigmas[i] = if mid < 1e-6: 1e-6 else: mid

proc buildFuzzySimplicialSet*(ds: PointDataset, k: int, setOpMixRatio: float64 = 1.0): FuzzySimplicialSet =
  result.nPoints = ds.nPoints
  result.kNeighbors = k
  computeExactKnn(ds, k, result.knnIndices, result.knnDists)
  smoothKnnDist(result.knnDists, ds.nPoints, k, 1.0, result.sigmas, result.rhos)

  # Build directed sparse adjacency rows sorted by dst so symmetric union is O(N*k)
  let n = ds.nPoints
  var dirDst = newSeq[int32](n * k)
  var dirW = newSeq[float64](n * k)
  var rowCount = newSeq[int32](n)

  for i in 0 ..< n:
    let base = i * k
    var cnt = 0
    for m in 0 ..< k:
      let j = result.knnIndices[base + m]
      if j == int32(i) or j < 0:
        continue
      let d = result.knnDists[base + m]
      var w = 1.0
      if d - result.rhos[i] > 0.0:
        w = expDet(-(d - result.rhos[i]) / result.sigmas[i])
      dirDst[base + cnt] = j
      dirW[base + cnt] = w
      inc cnt
    rowCount[i] = int32(cnt)

  # Symmetrize into undirected/bidirectional edge list: w_sym = r*(p + q - p*q) + (1-r)*(p*q)
  # Emit (u, v) for all u < v where p_uv > 0 or p_vu > 0
  result.edges = @[]
  for i in 0 ..< n:
    let cntI = int(rowCount[i])
    let baseI = i * k
    for idxI in 0 ..< cntI:
      let j = int(dirDst[baseI + idxI])
      let p_ij = dirW[baseI + idxI]

      # Lookup p_ji in row j
      var p_ji = 0.0
      let cntJ = int(rowCount[j])
      let baseJ = j * k
      for idxJ in 0 ..< cntJ:
        if int(dirDst[baseJ + idxJ]) == i:
          p_ji = dirW[baseJ + idxJ]
          break

      if i < j or p_ji == 0.0:
        let prod = p_ij * p_ji
        let unionW = p_ij + p_ji - prod
        let w = setOpMixRatio * unionW + (1.0 - setOpMixRatio) * prod
        if w > 1e-6:
          result.edges.add(FuzzyEdge(src: int32(i), dst: int32(j), weight: w))
          result.edges.add(FuzzyEdge(src: int32(j), dst: int32(i), weight: w))
