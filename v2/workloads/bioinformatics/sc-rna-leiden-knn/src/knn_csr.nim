import expr_matrix

proc simd_cosine_dot*(a, b: ptr float32, dim: int32): float32 {.importc.}

type
  CsrGraph* = object
    n*: int
    rowPtr*: seq[int32]
    colIdx*: seq[int32]
    weights*: seq[float32]
    nodeWeight*: seq[float32] # Weighted degree k_i (for modularity)
    nodeSize*: seq[int32]     # Number of original cells represented by super-node
    totalWeight*: float64     # Sum of all directed edge weights (2m)

type
  NeighborCand = object
    idx: int32
    sim: float32

# Builds a symmetric cosine-similarity k-NN graph stored in CSR format using SIMD128 dot products.
proc buildCosineKnnCsr*(cohort: ScRnaCohort, kNeighbors: int): CsrGraph =
  let n = cohort.numCells
  let dim = int32(cohort.numGenes)

  # 1. Find top-k cosine neighbors per cell using SIMD128 dot products
  var topNbrs = newSeq[NeighborCand](n * kNeighbors)
  for i in 0 ..< n:
    let ai = unsafeAddr cohort.expr[i * cohort.numGenes]
    let base = i * kNeighbors
    for t in 0 ..< kNeighbors:
      topNbrs[base + t] = NeighborCand(idx: -1, sim: -1.0'f32)

    for j in 0 ..< n:
      if i == j:
        continue
      let bj = unsafeAddr cohort.expr[j * cohort.numGenes]
      let sim = simd_cosine_dot(ai, bj, dim)
      if sim <= 0.05'f32:
        continue
      # Insert into sorted top-k buffer (ascending order? keep min at slot 0 or descending!)
      if sim > topNbrs[base + kNeighbors - 1].sim:
        var pos = kNeighbors - 1
        while pos > 0 and sim > topNbrs[base + pos - 1].sim:
          topNbrs[base + pos] = topNbrs[base + pos - 1]
          dec pos
        topNbrs[base + pos] = NeighborCand(idx: int32(j), sim: sim)

  # 2. Symmetrize k-NN graph (mutual edges get SNN boost; directed edges symmetrized via max)
  var adjIdx = newSeq[seq[int32]](n)
  var adjW = newSeq[seq[float32]](n)

  for i in 0 ..< n:
    let base = i * kNeighbors
    for t in 0 ..< kNeighbors:
      let nb = topNbrs[base + t]
      if nb.idx < 0:
        break
      let j = int(nb.idx)
      # Check if mutual neighbor for SNN-weighted affinity
      var mutual = false
      let jBase = j * kNeighbors
      for s in 0 ..< kNeighbors:
        if topNbrs[jBase + s].idx == int32(i):
          mutual = true
          break
      let w = if mutual: nb.sim * 1.25'f32 else: nb.sim * 0.75'f32

      # Insert (i -> j) and (j -> i) keeping max weight if already present
      var foundIJ = false
      for p in 0 ..< adjIdx[i].len:
        if adjIdx[i][p] == int32(j):
          if w > adjW[i][p]: adjW[i][p] = w
          foundIJ = true
          break
      if not foundIJ:
        adjIdx[i].add(int32(j))
        adjW[i].add(w)

      var foundJI = false
      for p in 0 ..< adjIdx[j].len:
        if adjIdx[j][p] == int32(i):
          if w > adjW[j][p]: adjW[j][p] = w
          foundJI = true
          break
      if not foundJI:
        adjIdx[j].add(int32(i))
        adjW[j].add(w)

  # 3. Pack into CSR adjacency structure
  result.n = n
  result.rowPtr = newSeq[int32](n + 1)
  result.nodeWeight = newSeq[float32](n)
  result.nodeSize = newSeq[int32](n)

  var totalEdges = 0
  for i in 0 ..< n:
    result.rowPtr[i] = int32(totalEdges)
    totalEdges += adjIdx[i].len
    result.nodeSize[i] = 1
  result.rowPtr[n] = int32(totalEdges)

  result.colIdx = newSeq[int32](totalEdges)
  result.weights = newSeq[float32](totalEdges)

  var totalW = 0.0
  for i in 0 ..< n:
    let start = int(result.rowPtr[i])
    var deg = 0.0'f32
    for k in 0 ..< adjIdx[i].len:
      let w = adjW[i][k]
      result.colIdx[start + k] = adjIdx[i][k]
      result.weights[start + k] = w
      deg += w
    result.nodeWeight[i] = deg
    totalW += float64(deg)
  result.totalWeight = totalW
