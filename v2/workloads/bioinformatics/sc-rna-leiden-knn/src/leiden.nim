import std/deques
import knn_csr

type
  LeidenResult* = object
    labels*: seq[int32]
    numClusters*: int
    modularity*: float64
    levels*: int
    totalMoves*: int

proc computeModularity*(g: CsrGraph, comm: seq[int32], gamma: float64): float64 =
  if g.totalWeight <= 1e-12:
    return 0.0
  var maxC = 0
  for c in comm:
    if int(c) > maxC: maxC = int(c)
  var commDeg = newSeq[float64](maxC + 1)
  var internalW = 0.0
  for u in 0 ..< g.n:
    let cu = int(comm[u])
    commDeg[cu] += float64(g.nodeWeight[u])
    let s = int(g.rowPtr[u])
    let e = int(g.rowPtr[u + 1])
    for idx in s ..< e:
      let v = int(g.colIdx[idx])
      if int(comm[v]) == cu:
        internalW += float64(g.weights[idx])
  let inv2m = 1.0 / g.totalWeight
  var q = internalW * inv2m
  for c in 0 .. maxC:
    let dc = commDeg[c]
    q -= gamma * (dc * dc) * inv2m * inv2m
  q

# Fast local moving phase with FIFO refinement queue (Traag et al. 2019 Algorithm 2)
proc localMovingQueue(
  g: CsrGraph,
  comm: var seq[int32],
  gamma: float64,
  movesOut: var int
): bool =
  let n = g.n
  if n == 0 or g.totalWeight <= 1e-12:
    return false

  var commDeg = newSeq[float64](n)
  var commSize = newSeq[int32](n)
  for u in 0 ..< n:
    let c = int(comm[u])
    commDeg[c] += float64(g.nodeWeight[u])
    commSize[c] += 1

  var queue = initDeque[int32](n)
  var inQueue = newSeq[bool](n)
  for u in 0 ..< n:
    queue.addLast(int32(u))
    inQueue[u] = true

  var nbrCommW = newSeq[float64](n)
  var touched = newSeq[int32](0)
  let inv2m = 1.0 / g.totalWeight
  var movedAny = false
  let maxSteps = n * 16
  var steps = 0

  while queue.len > 0 and steps < maxSteps:
    inc steps
    let u = int(queue.popFirst())
    inQueue[u] = false

    let oldC = int(comm[u])
    let ku = float64(g.nodeWeight[u])
    commDeg[oldC] -= ku
    commSize[oldC] -= 1

    # Accumulate edge weights from u to each neighboring community
    touched.setLen(0)
    let s = int(g.rowPtr[u])
    let e = int(g.rowPtr[u + 1])
    for idx in s ..< e:
      let v = int(g.colIdx[idx])
      if v == u:
        continue
      let cv = int(comm[v])
      if nbrCommW[cv] == 0.0:
        touched.add(int32(cv))
      nbrCommW[cv] += float64(g.weights[idx])

    let wOld = nbrCommW[oldC]
    var bestC = oldC
    var bestGain = 0.0

    # Evaluate modularity change relative to staying in `oldC` (or moving to empty comm if isolated)
    let baseScore = wOld - gamma * ku * commDeg[oldC] * inv2m
    for tc in touched:
      let c = int(tc)
      if c == oldC:
        continue
      let gain = (nbrCommW[c] - gamma * ku * commDeg[c] * inv2m) - baseScore
      if gain > bestGain + 1e-11 or (abs(gain - bestGain) <= 1e-11 and gain > 1e-11 and c < bestC):
        bestGain = gain
        bestC = c

    # Also allow moving to an empty community if removing from oldC yields positive gain
    if commSize[oldC] > 0 and baseScore < -1e-11:
      for emptyC in 0 ..< n:
        if commSize[emptyC] == 0:
          let gainEmpty = -baseScore
          if gainEmpty > bestGain + 1e-11:
            bestGain = gainEmpty
            bestC = emptyC
          break

    # Clear sparse accumulator
    for tc in touched:
      nbrCommW[int(tc)] = 0.0

    comm[u] = int32(bestC)
    commDeg[bestC] += ku
    commSize[bestC] += 1

    if bestC != oldC:
      movedAny = true
      inc movesOut
      for idx in s ..< e:
        let v = int(g.colIdx[idx])
        if int(comm[v]) != bestC and not inQueue[v]:
          queue.addLast(int32(v))
          inQueue[v] = true

  movedAny

# Leiden Refinement Phase: splits each coarse community S into well-connected refined
# sub-communities so aggregated super-nodes are guaranteed connected.
proc refinePartition(
  g: CsrGraph,
  coarseComm: seq[int32],
  gamma: float64
): seq[int32] =
  let n = g.n
  result = newSeq[int32](n)
  for i in 0 ..< n:
    result[i] = int32(i)

  var coarseDeg = newSeq[float64](n)
  var refDeg = newSeq[float64](n)
  var refSize = newSeq[int32](n)
  var internalCoarseW = newSeq[float64](n)

  for u in 0 ..< n:
    let sc = int(coarseComm[u])
    coarseDeg[sc] += float64(g.nodeWeight[u])
    refDeg[u] = float64(g.nodeWeight[u])
    refSize[u] = 1
    let s = int(g.rowPtr[u])
    let e = int(g.rowPtr[u + 1])
    for idx in s ..< e:
      let v = int(g.colIdx[idx])
      if v != u and int(coarseComm[v]) == sc:
        internalCoarseW[u] += float64(g.weights[idx])

  let inv2m = 1.0 / g.totalWeight
  var nbrRefW = newSeq[float64](n)
  var touched = newSeq[int32](0)

  for u in 0 ..< n:
    if refSize[u] != 1:
      continue # Already merged
    let sc = int(coarseComm[u])
    let ku = float64(g.nodeWeight[u])
    # Well-connectedness criterion within coarse community S
    if internalCoarseW[u] < gamma * ku * (coarseDeg[sc] - ku) * inv2m - 1e-9:
      continue

    touched.setLen(0)
    let s = int(g.rowPtr[u])
    let e = int(g.rowPtr[u + 1])
    for idx in s ..< e:
      let v = int(g.colIdx[idx])
      if v == u or int(coarseComm[v]) != sc:
        continue
      let rv = int(result[v])
      if nbrRefW[rv] == 0.0:
        touched.add(int32(rv))
      nbrRefW[rv] += float64(g.weights[idx])

    var bestR = u
    var bestGain = 0.0
    for tr in touched:
      let r = int(tr)
      if r == u:
        continue
      # Target sub-community `r` must also be well-connected to S \ r
      let gain = nbrRefW[r] - gamma * ku * refDeg[r] * inv2m
      if gain > bestGain + 1e-11:
        bestGain = gain
        bestR = r

    for tr in touched:
      nbrRefW[int(tr)] = 0.0

    if bestR != u:
      result[u] = int32(bestR)
      refDeg[bestR] += ku
      refDeg[u] = 0.0
      refSize[bestR] += 1
      refSize[u] = 0

# Relabels a partition densely into [0 .. numParts-1]
proc compressLabels(labels: var seq[int32]): int =
  let n = labels.len
  var remap = newSeq[int32](n)
  for i in 0 ..< n:
    remap[i] = -1
  var nextId: int32 = 0
  for i in 0 ..< n:
    let c = int(labels[i])
    if remap[c] < 0:
      remap[c] = nextId
      inc nextId
    labels[i] = remap[c]
  int(nextId)

# Aggregates CSR graph according to refined partition `part` and maps coarse labels to super-nodes
proc aggregateGraph(
  g: CsrGraph,
  part: seq[int32],
  numParts: int,
  coarseComm: seq[int32],
  outCoarse: var seq[int32]
): CsrGraph =
  result.n = numParts
  result.rowPtr = newSeq[int32](numParts + 1)
  result.nodeWeight = newSeq[float32](numParts)
  result.nodeSize = newSeq[int32](numParts)
  outCoarse = newSeq[int32](numParts)

  var grouped = newSeq[seq[int32]](numParts)
  for u in 0 ..< g.n:
    let pu = int(part[u])
    grouped[pu].add(int32(u))
    result.nodeWeight[pu] += g.nodeWeight[u]
    result.nodeSize[pu] += g.nodeSize[u]
    outCoarse[pu] = coarseComm[u]

  # Compress `outCoarse` labels into [0 .. numParts-1]
  discard compressLabels(outCoarse)

  var accW = newSeq[float64](numParts)
  var touched = newSeq[int32](0)
  var allCols = newSeq[int32](0)
  var allWeights = newSeq[float32](0)

  for pu in 0 ..< numParts:
    result.rowPtr[pu] = int32(allCols.len)
    touched.setLen(0)
    for u32 in grouped[pu]:
      let u = int(u32)
      let s = int(g.rowPtr[u])
      let e = int(g.rowPtr[u + 1])
      for idx in s ..< e:
        let pv = int(part[int(g.colIdx[idx])])
        if pv == pu:
          continue # Self-loop contribution is already tracked in nodeWeight[pu]!
        if accW[pv] == 0.0:
          touched.add(int32(pv))
        accW[pv] += float64(g.weights[idx])

    for pv32 in touched:
      let pv = int(pv32)
      allCols.add(pv32)
      allWeights.add(float32(accW[pv]))
      accW[pv] = 0.0

  result.rowPtr[numParts] = int32(allCols.len)
  result.colIdx = move allCols
  result.weights = move allWeights
  result.totalWeight = g.totalWeight

# Full multi-level Leiden community detection on CSR k-NN graph
proc runLeiden*(initialGraph: CsrGraph, gamma: float64): LeidenResult =
  let n0 = initialGraph.n
  var globalAssign = newSeq[int32](n0)
  for i in 0 ..< n0:
    globalAssign[i] = int32(i)

  var curGraph = initialGraph
  var comm = newSeq[int32](n0)
  for i in 0 ..< n0:
    comm[i] = int32(i)

  var levels = 0
  var totalMoves = 0

  for lvl in 0 ..< 8:
    inc levels
    discard localMovingQueue(curGraph, comm, gamma, totalMoves)
    let numCoarse = compressLabels(comm)

    # Terminate if every node is its own coarse community or only 1 community remains
    if numCoarse == curGraph.n or numCoarse <= 1:
      for i in 0 ..< n0:
        globalAssign[i] = comm[int(globalAssign[i])]
      break

    var refined = refinePartition(curGraph, comm, gamma)
    let numRefined = compressLabels(refined)

    if numRefined == curGraph.n:
      for i in 0 ..< n0:
        globalAssign[i] = comm[int(globalAssign[i])]
      break

    # Map original cells through refined partition
    for i in 0 ..< n0:
      globalAssign[i] = refined[int(globalAssign[i])]

    var nextCoarse: seq[int32]
    curGraph = aggregateGraph(curGraph, refined, numRefined, comm, nextCoarse)
    comm = move nextCoarse

  let numClusters = compressLabels(globalAssign)
  let modQ = computeModularity(initialGraph, globalAssign, gamma)
  LeidenResult(
    labels: globalAssign,
    numClusters: numClusters,
    modularity: modQ,
    levels: levels,
    totalMoves: totalMoves,
  )
