{.push checks: off.}

import dataset
import kmeans

proc pq_simd_sub_vec*(a, b, outVec: ptr float32, dim: cint) {.importc.}
proc pq_simd_build_lut*(residual, subCentroids, lut: ptr float32, M, K_sub, d_sub: cint) {.importc.}
proc pq_simd_adc_scan*(codes: ptr uint8, count: cint, lut: ptr float32, K_sub: cint, outDists: ptr float32) {.importc.}

type
  IvfPqIndex* = object
    coarseCentroids*: seq[float32]  # [IVF_K * DIM]
    pqCentroids*: seq[float32]      # [PQ_M * PQ_KSUB * PQ_DSUB]
    cellOffsets*: seq[int32]        # [IVF_K + 1]
    cellVecIds*: seq[int32]         # [DB_N]
    cellLabels*: seq[int32]         # [DB_N]
    cellCodes*: seq[uint8]          # [DB_N * PQ_M] contiguous per IVF cell

  NeighborCand* = object
    dist*: float32
    label*: int32
    vecId*: int32

proc buildIvfPqIndex*(ds: EmbeddingDataset): IvfPqIndex =
  var idx: IvfPqIndex
  idx.coarseCentroids = newSeq[float32](IVF_K * DIM)
  idx.pqCentroids = newSeq[float32](PQ_M * PQ_KSUB * PQ_DSUB)
  idx.cellOffsets = newSeq[int32](IVF_K + 1)
  idx.cellVecIds = newSeq[int32](DB_N)
  idx.cellLabels = newSeq[int32](DB_N)
  idx.cellCodes = newSeq[uint8](DB_N * PQ_M)

  # 1. Train coarse IVF k-means centroids
  var coarseAssign = newSeq[int32](DB_N)
  trainKMeans(ds.dbVecs, DB_N, DIM, IVF_K, 10, DIM, 0, idx.coarseCentroids, coarseAssign)

  # 2. Compute residual vectors r_i = x_i - C_coarse[assign[i]]
  var residuals = newSeq[float32](DB_N * DIM)
  for i in 0 ..< DB_N:
    let cell = int(coarseAssign[i])
    pq_simd_sub_vec(
      unsafeAddr ds.dbVecs[i * DIM],
      addr idx.coarseCentroids[cell * DIM],
      addr residuals[i * DIM],
      cint(DIM),
    )

  # 3. Train M=8 subspace PQ codebooks on residuals and encode residuals
  var rawCodes = newSeq[uint8](DB_N * PQ_M)
  var subCentroids = newSeq[float32](PQ_KSUB * PQ_DSUB)
  var subAssign = newSeq[int32](DB_N)

  for m in 0 ..< PQ_M:
    let off = m * PQ_DSUB
    trainKMeans(residuals, DB_N, PQ_DSUB, PQ_KSUB, 8, DIM, off, subCentroids, subAssign)
    let cBase = m * PQ_KSUB * PQ_DSUB
    for i in 0 ..< PQ_KSUB * PQ_DSUB:
      idx.pqCentroids[cBase + i] = subCentroids[i]
    for i in 0 ..< DB_N:
      rawCodes[i * PQ_M + m] = uint8(subAssign[i])

  # 4. Pack inverted lists contiguously by coarse cell (CSR layout)
  var counts = newSeq[int32](IVF_K)
  for i in 0 ..< DB_N:
    inc counts[int(coarseAssign[i])]

  var running = 0'i32
  for c in 0 ..< IVF_K:
    idx.cellOffsets[c] = running
    running += counts[c]
  idx.cellOffsets[IVF_K] = running

  var cursors = newSeq[int32](IVF_K)
  for c in 0 ..< IVF_K:
    cursors[c] = idx.cellOffsets[c]

  for i in 0 ..< DB_N:
    let cell = int(coarseAssign[i])
    let pos = int(cursors[cell])
    inc cursors[cell]
    idx.cellVecIds[pos] = int32(i)
    idx.cellLabels[pos] = ds.dbLabels[i]
    for m in 0 ..< PQ_M:
      idx.cellCodes[pos * PQ_M + m] = rawCodes[i * PQ_M + m]

  idx

proc pushTopK(heap: var array[TOP_K, NeighborCand], heapLen: var int, cand: NeighborCand) {.inline.} =
  if heapLen < TOP_K:
    var i = heapLen
    heap[i] = cand
    inc heapLen
    # Sift up (max-heap by dist)
    while i > 0:
      let p = (i - 1) shr 1
      if heap[p].dist >= heap[i].dist:
        break
      let tmp = heap[p]
      heap[p] = heap[i]
      heap[i] = tmp
      i = p
  elif cand.dist < heap[0].dist:
    heap[0] = cand
    var i = 0
    while true:
      let l = 2 * i + 1
      let r = l + 1
      var largest = i
      if l < TOP_K and heap[l].dist > heap[largest].dist:
        largest = l
      if r < TOP_K and heap[r].dist > heap[largest].dist:
        largest = r
      if largest == i:
        break
      let tmp = heap[i]
      heap[i] = heap[largest]
      heap[largest] = tmp
      i = largest

proc queryIvfPqKnn*(
  idx: IvfPqIndex,
  query: ptr float32,
  nprobe: int,
  resBuf: var seq[float32],
  lutBuf: var seq[float32],
  distBuf: var seq[float32],
): tuple[predClass: int32, top1Dist: float32, scanned: int] =
  # 1. Select `nprobe` nearest coarse centroids
  var probeIds: array[8, int32]
  var probeDists: array[8, float32]
  for p in 0 ..< nprobe:
    probeIds[p] = -1
    probeDists[p] = 1e30'f32

  for c in 0 ..< IVF_K:
    let d = pq_simd_l2_sq(query, unsafeAddr idx.coarseCentroids[c * DIM], cint(DIM))
    if d < probeDists[nprobe - 1]:
      var pos = nprobe - 1
      while pos > 0 and d < probeDists[pos - 1]:
        probeDists[pos] = probeDists[pos - 1]
        probeIds[pos] = probeIds[pos - 1]
        dec pos
      probeDists[pos] = d
      probeIds[pos] = int32(c)

  var heap: array[TOP_K, NeighborCand]
  var heapLen = 0
  var totalScanned = 0

  # 2. Scan probed IVF lists using 8-subspace PQ Asymmetric Distance Computation (ADC)
  for p in 0 ..< nprobe:
    let cell = int(probeIds[p])
    if cell < 0: continue
    let startPos = int(idx.cellOffsets[cell])
    let endPos = int(idx.cellOffsets[cell + 1])
    let cnt = endPos - startPos
    if cnt <= 0: continue

    pq_simd_sub_vec(query, unsafeAddr idx.coarseCentroids[cell * DIM], addr resBuf[0], cint(DIM))
    pq_simd_build_lut(addr resBuf[0], unsafeAddr idx.pqCentroids[0], addr lutBuf[0], cint(PQ_M), cint(PQ_KSUB), cint(PQ_DSUB))
    pq_simd_adc_scan(unsafeAddr idx.cellCodes[startPos * PQ_M], cint(cnt), addr lutBuf[0], cint(PQ_KSUB), addr distBuf[0])

    for i in 0 ..< cnt:
      let d = distBuf[i]
      if heapLen < TOP_K or d < heap[0].dist:
        pushTopK(heap, heapLen, NeighborCand(
          dist: d,
          label: idx.cellLabels[startPos + i],
          vecId: idx.cellVecIds[startPos + i],
        ))
    totalScanned += cnt

  # 3. Distance-weighted k-NN majority vote across classes
  var votes: array[NUM_CLASSES, float32]
  var bestDist = 1e30'f32
  for i in 0 ..< heapLen:
    if heap[i].dist < bestDist:
      bestDist = heap[i].dist
    let w = 1.0'f32 / (heap[i].dist + 1e-2'f32)
    votes[int(heap[i].label)] += w

  var bestClass = 0'i32
  var bestVote = votes[0]
  for c in 1 ..< NUM_CLASSES:
    if votes[c] > bestVote:
      bestVote = votes[c]
      bestClass = int32(c)

  (bestClass, bestDist, totalScanned)
