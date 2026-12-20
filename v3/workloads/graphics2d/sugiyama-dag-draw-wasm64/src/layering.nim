import dag

# Phase 1: Eades-Lin-Smyth greedy feedback-arc-set cycle breaking
proc breakCycles*(g: var DagGraph): int32 =
  let n = g.numNodes
  var removed: array[MaxNodes, bool]
  var inDeg: array[MaxNodes, int32]
  var outDeg: array[MaxNodes, int32]
  var seqOrder: array[MaxNodes, int32]
  var posOf: array[MaxNodes, int32]

  g.rebuildAdjacency()
  for i in 0..<n:
    removed[i] = false
    inDeg[i] = g.inCount[i]
    outDeg[i] = g.outCount[i]

  var leftIdx = 0'i32
  var rightIdx = n - 1
  var remCount = n

  while remCount > 0:
    # Remove all sinks
    var progressed = true
    while progressed and remCount > 0:
      progressed = false
      for u in 0..<n:
        if not removed[u] and outDeg[u] == 0:
          removed[u] = true
          seqOrder[rightIdx] = u
          dec rightIdx
          dec remCount
          progressed = true
          for k in 0..<g.inCount[u]:
            let p = g.inAdj[g.inStart[u] + k]
            if not removed[p]: dec outDeg[p]
          for k in 0..<g.outCount[u]:
            let q = g.outAdj[g.outStart[u] + k]
            if not removed[q]: dec inDeg[q]

    # Remove all sources
    progressed = true
    while progressed and remCount > 0:
      progressed = false
      for u in 0..<n:
        if not removed[u] and inDeg[u] == 0:
          removed[u] = true
          seqOrder[leftIdx] = u
          inc leftIdx
          dec remCount
          progressed = true
          for k in 0..<g.outCount[u]:
            let q = g.outAdj[g.outStart[u] + k]
            if not removed[q]: dec inDeg[q]
          for k in 0..<g.inCount[u]:
            let p = g.inAdj[g.inStart[u] + k]
            if not removed[p]: dec outDeg[p]

    if remCount > 0:
      var bestU = -1'i32
      var bestDiff = -999999'i32
      for u in 0..<n:
        if not removed[u]:
          let d = outDeg[u] - inDeg[u]
          if d > bestDiff:
            bestDiff = d
            bestU = u
      if bestU >= 0:
        removed[bestU] = true
        seqOrder[leftIdx] = bestU
        inc leftIdx
        dec remCount
        for k in 0..<g.outCount[bestU]:
          let q = g.outAdj[g.outStart[bestU] + k]
          if not removed[q]: dec inDeg[q]
        for k in 0..<g.inCount[bestU]:
          let p = g.inAdj[g.inStart[bestU] + k]
          if not removed[p]: dec outDeg[p]

  for idx in 0..<n:
    posOf[seqOrder[idx]] = idx

  var revCount = 0'i32
  for e in 0..<g.numEdges:
    if g.edges[e].active:
      let u = g.edges[e].u
      let v = g.edges[e].v
      if posOf[u] > posOf[v]:
        g.edges[e].u = v
        g.edges[e].v = u
        g.edges[e].reversed = true
        inc revCount

  g.rebuildAdjacency()
  return revCount

# Phase 2: Longest-path layering + dummy node insertion for span > 1 edges
proc assignLayersAndDummies*(g: var DagGraph) =
  let n = g.origNodes
  var inDeg: array[MaxNodes, int32]
  var queue: array[MaxNodes, int32]
  var qh = 0'i32
  var qt = 0'i32

  for i in 0..<n:
    inDeg[i] = g.inCount[i]
    g.layer[i] = 0
    if inDeg[i] == 0:
      queue[qt] = i
      inc qt

  while qh < qt:
    let u = queue[qh]
    inc qh
    for k in 0..<g.outCount[u]:
      let v = g.outAdj[g.outStart[u] + k]
      if g.layer[u] + 1 > g.layer[v]:
        g.layer[v] = g.layer[u] + 1
      dec inDeg[v]
      if inDeg[v] == 0:
        queue[qt] = v
        inc qt

  var maxL = 0'i32
  for i in 0..<n:
    if g.layer[i] >= MaxLayers: g.layer[i] = MaxLayers - 1
    if g.layer[i] > maxL: maxL = g.layer[i]
  g.numLayers = maxL + 1

  # Split long edges (layer[v] - layer[u] > 1) with dummy nodes
  let origEdgeCount = g.numEdges
  for e in 0..<origEdgeCount:
    if not g.edges[e].active: continue
    let u = g.edges[e].u
    let v = g.edges[e].v
    let lu = g.layer[u]
    let lv = g.layer[v]
    if lv - lu > 1:
      g.edges[e].active = false
      var prev = u
      for lay in (lu + 1)..<lv:
        if g.numNodes >= MaxNodes or g.numEdges >= MaxEdges:
          break
        let d = g.numNodes
        inc g.numNodes
        g.isDummy[d] = true
        g.layer[d] = lay
        g.nodeWidth[d] = 4.0'f32
        g.addEdge(prev, d)
        prev = d
      g.addEdge(prev, v)

  g.rebuildAdjacency()

  # Populate initial layer lists
  for l in 0..<g.numLayers:
    g.layerCounts[l] = 0
  for i in 0..<g.numNodes:
    let l = g.layer[i]
    let cnt = g.layerCounts[l]
    if cnt < MaxPerLayer:
      g.layers[l][cnt] = i
      g.orderInLayer[i] = cnt
      g.layerCounts[l] = cnt + 1

proc countCrossingsBetween(g: DagGraph, l: int32): int32 =
  # Count inversions between edges (u in layer l -> v in layer l+1)
  var edgeU: array[MaxEdges, int32]
  var edgeV: array[MaxEdges, int32]
  var m = 0'i32
  let cnt = g.layerCounts[l]
  for idx in 0..<cnt:
    let u = g.layers[l][idx]
    for k in 0..<g.outCount[u]:
      let v = g.outAdj[g.outStart[u] + k]
      if g.layer[v] == l + 1 and m < MaxEdges:
        edgeU[m] = g.orderInLayer[u]
        edgeV[m] = g.orderInLayer[v]
        inc m

  var cross = 0'i32
  for i in 0..<m:
    for j in (i + 1)..<m:
      if (edgeU[i] < edgeU[j] and edgeV[i] > edgeV[j]) or
         (edgeU[i] > edgeU[j] and edgeV[i] < edgeV[j]):
        inc cross
  return cross

proc totalCrossings*(g: DagGraph): int32 =
  var sum = 0'i32
  for l in 0..<(g.numLayers - 1):
    sum += countCrossingsBetween(g, l)
  return sum

proc syncOrderInLayer(g: var DagGraph, l: int32) =
  let cnt = g.layerCounts[l]
  for i in 0..<cnt:
    g.orderInLayer[g.layers[l][i]] = i

proc barycenterSweep(g: var DagGraph, l: int32, useParents: bool) =
  let cnt = g.layerCounts[l]
  if cnt <= 1: return
  var bary: array[MaxPerLayer, float32]
  var nodes: array[MaxPerLayer, int32]

  for i in 0..<cnt:
    let v = g.layers[l][i]
    nodes[i] = v
    var sum = 0.0'f32
    var deg = 0'i32
    if useParents:
      for k in 0..<g.inCount[v]:
        let p = g.inAdj[g.inStart[v] + k]
        if g.layer[p] == l - 1:
          sum += float32(g.orderInLayer[p])
          inc deg
    else:
      for k in 0..<g.outCount[v]:
        let c = g.outAdj[g.outStart[v] + k]
        if g.layer[c] == l + 1:
          sum += float32(g.orderInLayer[c])
          inc deg
    bary[i] = if deg > 0: sum / float32(deg) else: float32(i)

  # Stable insertion sort by barycenter
  for i in 1..<cnt:
    let kn = nodes[i]
    let kb = bary[i]
    var j = i - 1
    while j >= 0 and bary[j] > kb:
      nodes[j + 1] = nodes[j]
      bary[j + 1] = bary[j]
      dec j
    nodes[j + 1] = kn
    bary[j + 1] = kb

  for i in 0..<cnt:
    g.layers[l][i] = nodes[i]
    g.orderInLayer[nodes[i]] = i

proc transposeImprove(g: var DagGraph, l: int32) =
  let cnt = g.layerCounts[l]
  if cnt <= 1: return
  var improved = true
  var passes = 0
  while improved and passes < 4:
    improved = false
    inc passes
    for i in 0..<(cnt - 1):
      let cBefore = (if l > 0: countCrossingsBetween(g, l - 1) else: 0'i32) +
                    (if l + 1 < g.numLayers: countCrossingsBetween(g, l) else: 0'i32)
      let a = g.layers[l][i]
      let b = g.layers[l][i + 1]
      g.layers[l][i] = b
      g.layers[l][i + 1] = a
      g.orderInLayer[b] = i
      g.orderInLayer[a] = i + 1
      let cAfter = (if l > 0: countCrossingsBetween(g, l - 1) else: 0'i32) +
                   (if l + 1 < g.numLayers: countCrossingsBetween(g, l) else: 0'i32)
      if cAfter < cBefore:
        improved = true
      else:
        g.layers[l][i] = a
        g.layers[l][i + 1] = b
        g.orderInLayer[a] = i
        g.orderInLayer[b] = i + 1

# Phase 3: Barycenter + Transpose crossing minimization
proc minimizeCrossings*(g: var DagGraph): (int32, int32) =
  let initCross = totalCrossings(g)
  var bestCross = initCross
  var bestLayers: array[MaxLayers, array[MaxPerLayer, int32]]
  for l in 0..<g.numLayers:
    for i in 0..<g.layerCounts[l]:
      bestLayers[l][i] = g.layers[l][i]

  for iter in 0..<8:
    if (iter and 1) == 0:
      for l in 1..<g.numLayers:
        barycenterSweep(g, l, true)
        transposeImprove(g, l)
    else:
      var l = g.numLayers - 2
      while l >= 0:
        barycenterSweep(g, l, false)
        transposeImprove(g, l)
        dec l
    let cur = totalCrossings(g)
    if cur < bestCross:
      bestCross = cur
      for l in 0..<g.numLayers:
        for i in 0..<g.layerCounts[l]:
          bestLayers[l][i] = g.layers[l][i]

  for l in 0..<g.numLayers:
    for i in 0..<g.layerCounts[l]:
      g.layers[l][i] = bestLayers[l][i]
    syncOrderInLayer(g, l)

  return (initCross, bestCross)
