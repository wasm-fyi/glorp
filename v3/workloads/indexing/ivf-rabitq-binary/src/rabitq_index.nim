import rabitq_types, rotation

proc rabitq_sqrtf(x: float32): float32 {.importc, cdecl.}
proc rabitq_asym_ip_simd(qPlanes: ptr uint8, dbCode: ptr uint8): int32 {.importc, cdecl.}

var
  gDataset*: array[NUM_VECS * DIM, float32]
  gQueries*: array[NUM_QUERIES * DIM, float32]
  gCentroids*: array[NUM_CLUSTERS * DIM, float32]
  gClusterCounts*: array[NUM_CLUSTERS, int32]
  gClusterOffsets*: array[NUM_CLUSTERS + 1, int32]
  gEntries*: array[NUM_VECS, RabitqEntry]
  gAssign*: array[NUM_VECS, int32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc nextFloatSigned(state: var uint64): float32 {.inline.} =
  # Zero-mean unit-scale Irwin-Hall(4) approximate normal in [-1, 1]
  var acc: int32 = 0
  for k in 0 ..< 4:
    let r = splitmix64(state)
    acc += int32((r and 0xFFFF'u64)) - 32768
  float32(acc) * (1.0'f32 / 65536.0'f32)

proc l2Sq(a: ptr float32, b: ptr float32): float32 {.inline.} =
  let pa = cast[ptr UncheckedArray[float32]](a)
  let pb = cast[ptr UncheckedArray[float32]](b)
  var s = 0.0'f32
  for i in 0 ..< DIM:
    let d = pa[i] - pb[i]
    s += d * d
  s

proc buildDatasetAndIndex*(seed: uint64) =
  var rng = seed
  initRotation(seed xor 0x524142495451'u64)

  # 1. Initialize 24 cluster centers and generate 1536 clustered vectors
  for c in 0 ..< NUM_CLUSTERS:
    for d in 0 ..< DIM:
      gCentroids[c * DIM + d] = nextFloatSigned(rng) * 2.5'f32

  for i in 0 ..< NUM_VECS:
    let c = i mod NUM_CLUSTERS
    let base = i * DIM
    let cbase = c * DIM
    for d in 0 ..< DIM:
      gDataset[base + d] = gCentroids[cbase + d] + nextFloatSigned(rng) * 0.45'f32

  for q in 0 ..< NUM_QUERIES:
    let c = (q * 5 + 3) mod NUM_CLUSTERS
    let qbase = q * DIM
    let cbase = c * DIM
    for d in 0 ..< DIM:
      gQueries[qbase + d] = gCentroids[cbase + d] + nextFloatSigned(rng) * 0.50'f32

  # 2. Run 4 Lloyd k-means iterations to build IVF coarse quantizer
  var sums: array[NUM_CLUSTERS * DIM, float32]
  for iter in 0 ..< 4:
    for c in 0 ..< NUM_CLUSTERS:
      gClusterCounts[c] = 0
      for d in 0 ..< DIM:
        sums[c * DIM + d] = 0.0'f32

    for i in 0 ..< NUM_VECS:
      let vp = addr gDataset[i * DIM]
      var bestC = 0
      var bestD = l2Sq(vp, addr gCentroids[0])
      for c in 1 ..< NUM_CLUSTERS:
        let d = l2Sq(vp, addr gCentroids[c * DIM])
        if d < bestD:
          bestD = d
          bestC = c
      gAssign[i] = int32(bestC)
      gClusterCounts[bestC] += 1
      for d in 0 ..< DIM:
        sums[bestC * DIM + d] += gDataset[i * DIM + d]

    for c in 0 ..< NUM_CLUSTERS:
      let cnt = gClusterCounts[c]
      if cnt > 0:
        let inv = 1.0'f32 / float32(cnt)
        for d in 0 ..< DIM:
          gCentroids[c * DIM + d] = sums[c * DIM + d] * inv

  # Compute CSR offsets for inverted lists
  gClusterOffsets[0] = 0
  for c in 0 ..< NUM_CLUSTERS:
    gClusterOffsets[c + 1] = gClusterOffsets[c] + gClusterCounts[c]

  var writePos: array[NUM_CLUSTERS, int32]
  for c in 0 ..< NUM_CLUSTERS:
    writePos[c] = gClusterOffsets[c]

  # 3. Quantize every residual vector with RaBitQ
  var residual: array[DIM, float32]
  var rotated: array[DIM, float32]
  const invSqrtD = 0.08838834764831844'f32

  for i in 0 ..< NUM_VECS:
    let c = int(gAssign[i])
    let pos = int(writePos[c])
    writePos[c] += 1

    let vBase = i * DIM
    let cBase = c * DIM
    for d in 0 ..< DIM:
      residual[d] = gDataset[vBase + d] - gCentroids[cBase + d]

    applyOrthogonalRotation(addr residual[0], rotated)

    var normSq = 0.0'f32
    for d in 0 ..< DIM:
      normSq += rotated[d] * rotated[d]
    let norm = rabitq_sqrtf(normSq)
    let invNorm = if norm > 1e-12'f32: 1.0'f32 / norm else: 0.0'f32

    var entry: RabitqEntry
    entry.vecId = uint32(i)
    entry.clusterId = uint16(c)
    entry.norm = norm
    entry.normSq = normSq

    for b in 0 ..< CODE_BYTES:
      entry.code[b] = 0'u8

    var ipSum = 0.0'f32
    var maxAbs = 1e-6'f32
    var onesCount: uint16 = 0
    for d in 0 ..< DIM:
      let rBar = rotated[d] * invNorm
      if rBar >= 0.0'f32:
        entry.code[d shr 3] = entry.code[d shr 3] or uint8(1'u32 shl (d and 7))
        ipSum += rBar * invSqrtD
        onesCount += 1'u16
      else:
        ipSum -= rBar * invSqrtD
      let a = if rBar >= 0.0'f32: rBar else: -rBar
      if a > maxAbs:
        maxAbs = a

    entry.popcnt = onesCount
    entry.rescale = if ipSum > 1e-12'f32: norm / ipSum else: 0.0'f32

    # Pack 4-bit refinement nibbles for top-M reranking
    let qScale = 7.0'f32 / maxAbs
    for d in 0 ..< DIM:
      let rBar = rotated[d] * invNorm
      var qi = int32(rBar * qScale + 7.5'f32)
      if qi < 0: qi = 0
      if qi > 15: qi = 15
      let byteIdx = d shr 1
      if (d and 1) == 0:
        entry.q4Code[byteIdx] = uint8(qi)
      else:
        entry.q4Code[byteIdx] = entry.q4Code[byteIdx] or uint8(qi shl 4)

    gEntries[pos] = entry

proc insertTopK(heap: var array[TOP_K, Neighbor], count: var int, cand: Neighbor) =
  if count < TOP_K:
    heap[count] = cand
    count += 1
    return
  var maxIdx = 0
  var maxDist = heap[0].dist
  for i in 1 ..< TOP_K:
    if heap[i].dist > maxDist:
      maxDist = heap[i].dist
      maxIdx = i
  if cand.dist < maxDist:
    heap[maxIdx] = cand

proc sortTopK(heap: var array[TOP_K, Neighbor], count: int) =
  for i in 0 ..< count:
    for j in (i + 1) ..< count:
      if heap[j].dist < heap[i].dist:
        let tmp = heap[i]
        heap[i] = heap[j]
        heap[j] = tmp

proc fnvMix(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runRabitqWorkload*(): RabitqSummary =
  buildDatasetAndIndex(0x4956465F52414251'u64)

  var summary: RabitqSummary
  summary.clusterDigest = 14695981039346656037'u64
  summary.queryDigest = 14695981039346656037'u64

  for c in 0 ..< NUM_CLUSTERS:
    summary.clusterDigest = fnvMix(summary.clusterDigest, uint64(gClusterCounts[c]))

  var qRes: array[DIM, float32]
  var qRot: array[DIM, float32]
  var qPlanes: array[4 * CODE_BYTES, uint8]
  var cOrder: array[NUM_CLUSTERS, Neighbor]
  const invSqrtD = 0.08838834764831844'f32

  for qi in 0 ..< NUM_QUERIES:
    let qBase = qi * DIM
    let qPtr = addr gQueries[qBase]

    # Rank coarse clusters by L2 distance
    for c in 0 ..< NUM_CLUSTERS:
      cOrder[c] = Neighbor(id: uint32(c), dist: l2Sq(qPtr, addr gCentroids[c * DIM]))
    for i in 0 ..< NPROBE:
      var best = i
      for j in (i + 1) ..< NUM_CLUSTERS:
        if cOrder[j].dist < cOrder[best].dist:
          best = j
      if best != i:
        let tmp = cOrder[i]
        cOrder[i] = cOrder[best]
        cOrder[best] = tmp

    var approxTop: array[TOP_K, Neighbor]
    var approxCount = 0

    for p in 0 ..< NPROBE:
      let c = int(cOrder[p].id)
      let cBase = c * DIM
      for d in 0 ..< DIM:
        qRes[d] = gQueries[qBase + d] - gCentroids[cBase + d]
      applyOrthogonalRotation(addr qRes[0], qRot)

      var qNormSq = 0.0'f32
      var minQ = qRot[0]
      var maxQ = qRot[0]
      for d in 0 ..< DIM:
        let v = qRot[d]
        qNormSq += v * v
        if v < minQ: minQ = v
        if v > maxQ: maxQ = v

      let span = if maxQ > minQ: maxQ - minQ else: 1e-6'f32
      let delta = span / 15.0'f32
      let invDelta = 15.0'f32 / span

      for i in 0 ..< (4 * CODE_BYTES):
        qPlanes[i] = 0'u8

      for d in 0 ..< DIM:
        var qInt = int32((qRot[d] - minQ) * invDelta + 0.5'f32)
        if qInt < 0: qInt = 0
        if qInt > 15: qInt = 15
        let byteIdx = d shr 3
        let bitMask = uint8(1'u32 shl (d and 7))
        for b in 0 ..< 4:
          if (qInt and int32(1 shl b)) != 0:
            qPlanes[b * CODE_BYTES + byteIdx] = qPlanes[b * CODE_BYTES + byteIdx] or bitMask

      # Sum of query coordinates for (-1) offset in binary x_bar = (2*x_b - 1)/sqrt(D)
      var qCoordSum = 0.0'f32
      for d in 0 ..< DIM:
        qCoordSum += qRot[d]

      let startIdx = int(gClusterOffsets[c])
      let endIdx = int(gClusterOffsets[c + 1])

      for idx in startIdx ..< endIdx:
        summary.totalScanned += 1'u64
        let ipPos = rabitq_asym_ip_simd(addr qPlanes[0], addr gEntries[idx].code[0])
        # Unbiased RaBitQ IP estimate:
        # <x_bar, q'> ~= invSqrtD * (2 * (delta * ipPos + minQ * popcnt(x_b)) - sum(q'))
        let dotPos = delta * float32(ipPos) + minQ * float32(gEntries[idx].popcnt)
        let ipEst = invSqrtD * (2.0'f32 * dotPos - qCoordSum)
        let distEst = gEntries[idx].normSq + qNormSq - 2.0'f32 * gEntries[idx].rescale * ipEst
        insertTopK(approxTop, approxCount, Neighbor(id: gEntries[idx].vecId, dist: distEst))

    sortTopK(approxTop, approxCount)

    # Exact brute-force ground truth for Recall@10 verification
    var exactTop: array[TOP_K, Neighbor]
    var exactCount = 0
    for i in 0 ..< NUM_VECS:
      let d = l2Sq(qPtr, addr gDataset[i * DIM])
      insertTopK(exactTop, exactCount, Neighbor(id: uint32(i), dist: d))
    sortTopK(exactTop, exactCount)

    for i in 0 ..< approxCount:
      summary.queryDigest = fnvMix(summary.queryDigest, uint64(approxTop[i].id))
      for j in 0 ..< exactCount:
        if approxTop[i].id == exactTop[j].id:
          summary.recallHits += 1'u64
          break

  summary
