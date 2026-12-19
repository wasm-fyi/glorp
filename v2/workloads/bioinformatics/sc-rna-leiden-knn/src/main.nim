import expr_matrix
import knn_csr
import leiden

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quant(x: float64): uint64 {.inline.} =
  let s = x * 10000.0
  uint64(int64(if s >= 0.0: s + 0.5 else: s - 0.5))

proc computeClusteringPurity(pred: seq[int32], truth: seq[int32], numClusters: int): float64 =
  var counts = newSeq[int](numClusters * NUM_TYPES)
  for i in 0 ..< pred.len:
    let c = int(pred[i])
    let t = int(truth[i])
    inc counts[c * NUM_TYPES + t]
  var correct = 0
  for c in 0 ..< numClusters:
    var best = 0
    for t in 0 ..< NUM_TYPES:
      let v = counts[c * NUM_TYPES + t]
      if v > best: best = v
    correct += best
  float64(correct) / float64(pred.len)

proc runPipeline(): uint64 =
  let cohort = generateScRnaCohort(0x5343_524E_4130_2026'u64)
  let graph = buildCosineKnnCsr(cohort, 12)
  let res = runLeiden(graph, 1.0)

  let purity = computeClusteringPurity(res.labels, cohort.trueType, res.numClusters)

  # Verify high modularity and accurate cell-type recovery
  if res.numClusters < 4 or res.numClusters > 12 or res.modularity < 0.50 or purity < 0.85:
    return 0xDEAD_0001_0000_0000'u64 or
      (uint64(res.numClusters and 0xFF) shl 16) or
      (quant(purity * 100.0) and 0xFFFF'u64)

  var h = 14695981039346656037'u64
  h = fnv1a64(h, uint64(res.numClusters))
  h = fnv1a64(h, uint64(res.levels))
  h = fnv1a64(h, uint64(res.totalMoves))
  h = fnv1a64(h, quant(res.modularity))
  h = fnv1a64(h, quant(purity * 100.0))
  h = fnv1a64(h, uint64(graph.colIdx.len))

  for i in 0 ..< res.labels.len:
    h = fnv1a64(h, uint64(res.labels[i]))
  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  runPipeline()
