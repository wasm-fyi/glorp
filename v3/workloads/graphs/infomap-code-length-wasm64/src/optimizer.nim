{.push checks: off.}

import mathdet
import graph
import mapeq

type
  InfomapResult* = object
    singletonL*: float64
    oneModuleL*: float64
    finalL*: float64
    numModules*: int32
    totalMoves*: int32
    coarsenLevels*: int32
    modAssign*: array[MaxNodes, int32]

  OptimizerWorkspace* = object
    gCurr*: FlowGraph
    gNext*: FlowGraph
    st*: PartitionState
    order*: array[MaxNodes, int32]
    candMods*: array[MaxNodes, int32]
    flowTo*: array[MaxNodes, float64]
    flowFrom*: array[MaxNodes, float64]
    seenStamp*: array[MaxNodes, int32]
    emptyMods*: array[MaxNodes, int32]
    # Coarsening map and super-edge aggregation
    superOfFine*: array[MaxNodes, int32]
    nextSuperOfFine*: array[MaxNodes, int32]
    compactMap*: array[MaxNodes, int32]
    edgeBuf*: array[MaxEdges, DirEdge]
    # Sparse pair accumulator for coarsening
    pairHead*: array[MaxNodes, int32]
    pairTo*: array[MaxEdges, int32]
    pairWeight*: array[MaxEdges, float64]
    pairNext*: array[MaxEdges, int32]

proc greedySingleNodeSweeps(ws: var OptimizerWorkspace, maxSweeps: int32, rng: var uint64): int32 =
  let n = ws.gCurr.n
  var stamp: int32 = 1
  for i in 0 ..< n:
    ws.seenStamp[i] = 0
    ws.order[i] = i

  var totalMoves: int32 = 0
  for sweep in 0 ..< maxSweeps:
    # Deterministic Fisher-Yates shuffle
    for i in countdown(n - 1, 1):
      let j = int32(splitmix64(rng) mod uint64(i + 1))
      let tmp = ws.order[i]
      ws.order[i] = ws.order[j]
      ws.order[j] = tmp

    var movedInSweep: int32 = 0
    for idxOrder in 0 ..< n:
      let u = ws.order[idxOrder]
      let srcMod = ws.st.modOf[u]

      inc stamp
      var candCount: int32 = 0

      # Always include srcMod in candidate table for fast lookup of flowToSrc / flowFromSrc
      ws.seenStamp[srcMod] = stamp
      ws.flowTo[srcMod] = 0.0
      ws.flowFrom[srcMod] = 0.0

      # Scan outgoing edges from u
      for e in ws.gCurr.fwdRow[u] ..< ws.gCurr.fwdRow[u + 1]:
        let v = ws.gCurr.fwdCol[e]
        if v == u: continue
        let mv = ws.st.modOf[v]
        if ws.seenStamp[mv] != stamp:
          ws.seenStamp[mv] = stamp
          ws.flowTo[mv] = 0.0
          ws.flowFrom[mv] = 0.0
          ws.candMods[candCount] = mv
          inc candCount
        ws.flowTo[mv] += ws.gCurr.fwdVal[e]

      # Scan incoming edges to u
      for e in ws.gCurr.revRow[u] ..< ws.gCurr.revRow[u + 1]:
        let v = ws.gCurr.revCol[e]
        if v == u: continue
        let mv = ws.st.modOf[v]
        if ws.seenStamp[mv] != stamp:
          ws.seenStamp[mv] = stamp
          ws.flowTo[mv] = 0.0
          ws.flowFrom[mv] = 0.0
          ws.candMods[candCount] = mv
          inc candCount
        ws.flowFrom[mv] += ws.gCurr.revVal[e]

      # Also allow moving u out into an empty module if srcMod has >1 nodes
      var emptyMod: int32 = -1
      if ws.st.mods[srcMod].count > ws.gCurr.nodeCount[u]:
        for m in 0 ..< n:
          if ws.st.mods[m].count == 0:
            emptyMod = m
            break
        if emptyMod >= 0:
          ws.seenStamp[emptyMod] = stamp
          ws.flowTo[emptyMod] = 0.0
          ws.flowFrom[emptyMod] = 0.0
          ws.candMods[candCount] = emptyMod
          inc candCount

      let flowToSrc = ws.flowTo[srcMod]
      let flowFromSrc = ws.flowFrom[srcMod]

      var bestMod = srcMod
      var bestDelta = -1e-11
      for ci in 0 ..< candCount:
        let dstMod = ws.candMods[ci]
        if dstMod == srcMod: continue
        let delta = evalMoveDelta(
          ws.st, ws.gCurr, u, dstMod,
          flowToSrc, flowFromSrc,
          ws.flowTo[dstMod], ws.flowFrom[dstMod]
        )
        if delta < bestDelta or (absDet(delta - bestDelta) <= 1e-15 and dstMod < bestMod):
          bestDelta = delta
          bestMod = dstMod

      if bestMod != srcMod:
        applyMove(
          ws.st, ws.gCurr, u, bestMod,
          flowToSrc, flowFromSrc,
          ws.flowTo[bestMod], ws.flowFrom[bestMod]
        )
        inc movedInSweep
        inc totalMoves

    if movedInSweep == 0:
      break
  totalMoves

proc coarsenNetwork(ws: var OptimizerWorkspace, fineN: int32): int32 =
  ## Contracts active modules in ws.st on ws.gCurr into super-nodes in ws.gNext.
  let n = ws.gCurr.n
  var newN: int32 = 0
  for m in 0 ..< n:
    if ws.st.mods[m].count > 0:
      ws.compactMap[m] = newN
      inc newN
    else:
      ws.compactMap[m] = -1

  if newN >= n:
    return 0

  # Update fine-node -> super-node mapping
  for f in 0 ..< fineN:
    let oldSup = ws.superOfFine[f]
    let m = ws.st.modOf[oldSup]
    ws.nextSuperOfFine[f] = ws.compactMap[m]
  for f in 0 ..< fineN:
    ws.superOfFine[f] = ws.nextSuperOfFine[f]

  # Aggregate super-node attributes
  for s in 0 ..< newN:
    ws.pairHead[s] = -1
    ws.gNext.nodeFlow[s] = 0.0
    ws.gNext.nodeCount[s] = 0
    ws.gNext.nodeDangling[s] = 0.0
    ws.gNext.nodeSelfFlow[s] = 0.0

  for u in 0 ..< n:
    let su = ws.compactMap[ws.st.modOf[u]]
    ws.gNext.nodeFlow[su] += ws.gCurr.nodeFlow[u]
    ws.gNext.nodeCount[su] += ws.gCurr.nodeCount[u]
    ws.gNext.nodeDangling[su] += ws.gCurr.nodeDangling[u]
    ws.gNext.nodeSelfFlow[su] += ws.gCurr.nodeSelfFlow[u]

  # Aggregate directed edges between distinct super-nodes and self-loops
  var poolSize: int32 = 0
  for u in 0 ..< n:
    let su = ws.compactMap[ws.st.modOf[u]]
    for e in ws.gCurr.fwdRow[u] ..< ws.gCurr.fwdRow[u + 1]:
      let v = ws.gCurr.fwdCol[e]
      let sv = ws.compactMap[ws.st.modOf[v]]
      let fval = ws.gCurr.fwdVal[e]
      if su == sv:
        ws.gNext.nodeSelfFlow[su] += fval
      else:
        var p = ws.pairHead[su]
        var found = false
        while p >= 0:
          if ws.pairTo[p] == sv:
            ws.pairWeight[p] += fval
            found = true
            break
          p = ws.pairNext[p]
        if not found and poolSize < MaxEdges:
          ws.pairTo[poolSize] = sv
          ws.pairWeight[poolSize] = fval
          ws.pairNext[poolSize] = ws.pairHead[su]
          ws.pairHead[su] = poolSize
          inc poolSize

  var ec: int32 = 0
  for su in 0 ..< newN:
    var p = ws.pairHead[su]
    while p >= 0:
      if ec < MaxEdges:
        ws.edgeBuf[ec] = DirEdge(u: su, v: ws.pairTo[p], w: ws.pairWeight[p])
        inc ec
      p = ws.pairNext[p]

  # Preserve super-node flow metadata while building CSR
  var savedFlow: array[MaxNodes, float64]
  var savedCount: array[MaxNodes, int32]
  var savedDang: array[MaxNodes, float64]
  var savedSelf: array[MaxNodes, float64]
  for s in 0 ..< newN:
    savedFlow[s] = ws.gNext.nodeFlow[s]
    savedCount[s] = ws.gNext.nodeCount[s]
    savedDang[s] = ws.gNext.nodeDangling[s]
    savedSelf[s] = ws.gNext.nodeSelfFlow[s]

  buildCsr(ws.gNext, newN, ws.edgeBuf, ec)
  ws.gNext.totalNodes = ws.gCurr.totalNodes
  for s in 0 ..< newN:
    ws.gNext.nodeFlow[s] = savedFlow[s]
    ws.gNext.nodeCount[s] = savedCount[s]
    ws.gNext.nodeDangling[s] = savedDang[s]
    ws.gNext.nodeSelfFlow[s] = savedSelf[s]

  ws.gCurr = ws.gNext
  newN

proc runMultilevelInfomap*(gOrig: FlowGraph, nodeEntropy: float64, seed: uint64, ws: var OptimizerWorkspace): InfomapResult =
  var res: InfomapResult
  var rng = seed
  let fineN = gOrig.n

  ws.gCurr = gOrig
  initOneModulePartition(ws.st, ws.gCurr, nodeEntropy)
  res.oneModuleL = ws.st.codeLength

  initSingletonPartition(ws.st, ws.gCurr, nodeEntropy)
  res.singletonL = ws.st.codeLength

  for f in 0 ..< fineN:
    ws.superOfFine[f] = f

  var totalMoves: int32 = 0
  var levels: int32 = 0

  # Phase 1 & 2: Multi-level Louvain-Infomap coarsening
  for lvl in 0 ..< 8:
    let moves = greedySingleNodeSweeps(ws, 24, rng)
    totalMoves += moves
    inc levels
    let nextN = coarsenNetwork(ws, fineN)
    if nextN <= 1 or moves == 0:
      break
    initSingletonPartition(ws.st, ws.gCurr, nodeEntropy)

  # Phase 3: Project back to original fine graph and perform fine-tuning sweep
  ws.gCurr = gOrig
  ws.st.nodeEntropy = nodeEntropy
  for f in 0 ..< fineN:
    ws.st.modOf[f] = ws.superOfFine[f]
  recomputeTerms(ws.st, ws.gCurr)
  totalMoves += greedySingleNodeSweeps(ws, 16, rng)

  # Compact final module IDs canonically in order of first appearance
  for m in 0 ..< fineN:
    ws.compactMap[m] = -1
  var finalMods: int32 = 0
  for f in 0 ..< fineN:
    let m = ws.st.modOf[f]
    if ws.compactMap[m] < 0:
      ws.compactMap[m] = finalMods
      inc finalMods
    res.modAssign[f] = ws.compactMap[m]

  for f in 0 ..< fineN:
    ws.st.modOf[f] = res.modAssign[f]
  recomputeTerms(ws.st, ws.gCurr)

  res.finalL = ws.st.codeLength
  res.numModules = finalMods
  res.totalMoves = totalMoves
  res.coarsenLevels = levels
  res
