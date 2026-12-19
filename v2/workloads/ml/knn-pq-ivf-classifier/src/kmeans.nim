{.push checks: off.}

proc pq_simd_l2_sq*(a, b: ptr float32, dim: cint): float32 {.importc.}

# Generic Lloyd's k-means trainer for `N` vectors of dimension `D` into `K` centroids.
proc trainKMeans*(
  vecs: seq[float32],
  N, D, K, iters: int,
  stride: int,
  vecOffset: int,
  centroids: var seq[float32],
  assign: var seq[int32],
) =
  # Deterministic stratified initialization across dataset
  let step = max(1, N div K)
  for k in 0 ..< K:
    let srcIdx = ((k * step + 7) mod N) * stride + vecOffset
    for d in 0 ..< D:
      centroids[k * D + d] = vecs[srcIdx + d]

  var counts = newSeq[int32](K)
  var sums = newSeq[float32](K * D)

  for _ in 0 ..< iters:
    for i in 0 ..< K * D:
      sums[i] = 0.0'f32
    for k in 0 ..< K:
      counts[k] = 0

    for i in 0 ..< N:
      let vPtr = unsafeAddr vecs[i * stride + vecOffset]
      var bestK = 0
      var bestDist = pq_simd_l2_sq(vPtr, addr centroids[0], cint(D))
      for k in 1 ..< K:
        let dist = pq_simd_l2_sq(vPtr, addr centroids[k * D], cint(D))
        if dist < bestDist:
          bestDist = dist
          bestK = k
      assign[i] = int32(bestK)
      inc counts[bestK]
      let sBase = bestK * D
      let vBase = i * stride + vecOffset
      for d in 0 ..< D:
        sums[sBase + d] += vecs[vBase + d]

    for k in 0 ..< K:
      let c = counts[k]
      if c > 0:
        let invC = 1.0'f32 / float32(c)
        for d in 0 ..< D:
          centroids[k * D + d] = sums[k * D + d] * invC
      else:
        # Deterministic fallback re-seeding for empty clusters
        let fallback = ((k * 131 + 17) mod N) * stride + vecOffset
        for d in 0 ..< D:
          centroids[k * D + d] = vecs[fallback + d]
