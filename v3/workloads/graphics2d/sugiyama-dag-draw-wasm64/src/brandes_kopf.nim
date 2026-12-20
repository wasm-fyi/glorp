import dag

# Phase 4: Brandes-Kopf horizontal coordinate assignment (4 directional sweeps + median)
const NodeSep = 28.0'f32

proc markType1Conflicts(g: DagGraph, marked: var array[MaxEdges, bool]) =
  for i in 0..<MaxEdges:
    marked[i] = false
  if g.numLayers < 3: return

  # Flag non-inner segments crossing an inner segment (between two dummy nodes)
  for l in 1..<(g.numLayers - 1):
    let cntNext = g.layerCounts[l + 1]
    var k0 = 0'i32
    var l1 = 0'i32
    for lIdx in 0..<cntNext:
      let v = g.layers[l + 1][lIdx]
      var innerParent = -1'i32
      if g.isDummy[v]:
        for k in 0..<g.inCount[v]:
          let u = g.inAdj[g.inStart[v] + k]
          if g.isDummy[u] and g.layer[u] == l:
            innerParent = u
            break

      if innerParent >= 0 or lIdx == cntNext - 1:
        let k1 = if innerParent >= 0: g.orderInLayer[innerParent] else: g.layerCounts[l] - 1
        while l1 <= lIdx:
          let w = g.layers[l + 1][l1]
          for e in 0..<g.numEdges:
            if g.edges[e].active and g.edges[e].v == w and g.layer[g.edges[e].u] == l:
              let uOrd = g.orderInLayer[g.edges[e].u]
              if (uOrd < k0 or uOrd > k1) and not (g.isDummy[g.edges[e].u] and g.isDummy[w]):
                marked[e] = true
          inc l1
        k0 = k1

proc hasType1Conflict(g: DagGraph, marked: array[MaxEdges, bool], u, v: int32): bool =
  for e in 0..<g.numEdges:
    if g.edges[e].active and marked[e]:
      if (g.edges[e].u == u and g.edges[e].v == v) or
         (g.edges[e].u == v and g.edges[e].v == u):
        return true
  return false

proc verticalAlignment(
  g: DagGraph,
  marked: array[MaxEdges, bool],
  downward: bool,
  leftToRight: bool,
  root: var array[MaxNodes, int32],
  align: var array[MaxNodes, int32]
) =
  let n = g.numNodes
  for i in 0..<n:
    root[i] = i
    align[i] = i

  var medBuf: array[MaxPerLayer, int32]

  for stepL in 0..<g.numLayers:
    let l = if downward: stepL else: (g.numLayers - 1 - stepL)
    let cnt = g.layerCounts[l]
    var r = if leftToRight: -1'i32 else: MaxPerLayer

    for stepI in 0..<cnt:
      let i = if leftToRight: stepI else: (cnt - 1 - stepI)
      let v = g.layers[l][i]

      # Collect neighbors in previous layer (l-1 if downward, l+1 if upward)
      var d = 0'i32
      if downward and l > 0:
        for k in 0..<g.inCount[v]:
          let u = g.inAdj[g.inStart[v] + k]
          if g.layer[u] == l - 1:
            medBuf[d] = u
            inc d
      elif (not downward) and l + 1 < g.numLayers:
        for k in 0..<g.outCount[v]:
          let u = g.outAdj[g.outStart[v] + k]
          if g.layer[u] == l + 1:
            medBuf[d] = u
            inc d

      if d == 0: continue

      # Sort neighbors by orderInLayer
      for a in 1..<d:
        let key = medBuf[a]
        let ko = g.orderInLayer[key]
        var b = a - 1
        while b >= 0 and g.orderInLayer[medBuf[b]] > ko:
          medBuf[b + 1] = medBuf[b]
          dec b
        medBuf[b + 1] = key

      let m1 = (d - 1) div 2
      let m2 = d div 2
      let cands = if leftToRight: [m1, m2] else: [m2, m1]
      let candLen = if m1 == m2: 1 else: 2

      for ci in 0..<candLen:
        if align[v] == v:
          let u = medBuf[cands[ci]]
          let posU = g.orderInLayer[u]
          let conflict = hasType1Conflict(g, marked, u, v)
          if not conflict:
            if (leftToRight and r < posU) or ((not leftToRight) and r > posU):
              align[u] = v
              root[v] = root[u]
              align[v] = root[v]
              r = posU

proc placeBlock(
  g: DagGraph,
  leftToRight: bool,
  root: array[MaxNodes, int32],
  align: array[MaxNodes, int32],
  sink: var array[MaxNodes, int32],
  shift: var array[MaxNodes, float32],
  placed: var array[MaxNodes, bool],
  xOut: var array[MaxNodes, float32],
  v: int32
) =
  if placed[v]: return
  placed[v] = true
  xOut[v] = 0.0'f32
  var w = v
  var guard = 0'i32
  while guard < MaxNodes:
    inc guard
    let lay = g.layer[w]
    let ord = g.orderInLayer[w]
    let hasPred = if leftToRight: (ord > 0) else: (ord + 1 < g.layerCounts[lay])
    if hasPred:
      let pred = if leftToRight: g.layers[lay][ord - 1] else: g.layers[lay][ord + 1]
      let u = root[pred]
      placeBlock(g, leftToRight, root, align, sink, shift, placed, xOut, u)
      if sink[v] == v:
        sink[v] = sink[u]
      let sep = 0.5'f32 * (g.nodeWidth[pred] + g.nodeWidth[w]) + NodeSep
      if sink[v] != sink[u]:
        let candShift = xOut[v] - xOut[u] - sep
        if candShift < shift[sink[u]]:
          shift[sink[u]] = candShift
      else:
        let candX = xOut[u] + sep
        if candX > xOut[v]:
          xOut[v] = candX
    w = align[w]
    if w == v: break

proc horizontalCompaction(
  g: DagGraph,
  leftToRight: bool,
  root: array[MaxNodes, int32],
  align: array[MaxNodes, int32],
  xOut: var array[MaxNodes, float32]
) =
  let n = g.numNodes
  var sink: array[MaxNodes, int32]
  var shift: array[MaxNodes, float32]
  var placed: array[MaxNodes, bool]

  for i in 0..<n:
    sink[i] = i
    shift[i] = 1.0e9'f32
    xOut[i] = -1.0e9'f32
    placed[i] = false

  for i in 0..<n:
    if root[i] == i:
      placeBlock(g, leftToRight, root, align, sink, shift, placed, xOut, i)

  for i in 0..<n:
    xOut[i] = xOut[root[i]]
    let s = sink[root[i]]
    if shift[s] < 1.0e8'f32:
      xOut[i] = xOut[i] + shift[s]

  if not leftToRight:
    for i in 0..<n:
      xOut[i] = -xOut[i]

proc computeBrandesKopf*(g: var DagGraph) =
  let n = g.numNodes
  var marked: array[MaxEdges, bool]
  markType1Conflicts(g, marked)

  var root: array[MaxNodes, int32]
  var align: array[MaxNodes, int32]
  var xs: array[4, array[MaxNodes, float32]]
  var minX: array[4, float32]
  var maxX: array[4, float32]

  let configs = [
    (true, true),   # UL
    (true, false),  # UR
    (false, true),  # LL
    (false, false)  # LR
  ]

  var minWidth = 1.0e9'f32
  var bestIdx = 0

  for c in 0..<4:
    let (down, ltr) = configs[c]
    verticalAlignment(g, marked, down, ltr, root, align)
    horizontalCompaction(g, ltr, root, align, xs[c])
    var mn = 1.0e9'f32
    var mx = -1.0e9'f32
    for i in 0..<n:
      if xs[c][i] < mn: mn = xs[c][i]
      if xs[c][i] > mx: mx = xs[c][i]
    minX[c] = mn
    maxX[c] = mx
    let w = mx - mn
    if w < minWidth:
      minWidth = w
      bestIdx = c

  # Align all 4 layouts to the smallest-width layout
  for c in 0..<4:
    let ltr = configs[c][1]
    let delta = if ltr: (minX[bestIdx] - minX[c]) else: (maxX[bestIdx] - maxX[c])
    for i in 0..<n:
      xs[c][i] += delta

  # Final x = average of middle two of 4 sorted values (Brandes-Kopf median)
  for i in 0..<n:
    var a0 = xs[0][i]
    var a1 = xs[1][i]
    var a2 = xs[2][i]
    var a3 = xs[3][i]
    if a0 > a1: swap(a0, a1)
    if a2 > a3: swap(a2, a3)
    if a0 > a2: swap(a0, a2)
    if a1 > a3: swap(a1, a3)
    if a1 > a2: swap(a1, a2)
    g.xCoord[i] = 0.5'f32 * (a1 + a2)

  # Enforce strict separation on each layer (cleanup pass after median)
  for l in 0..<g.numLayers:
    let cnt = g.layerCounts[l]
    for idx in 1..<cnt:
      let prev = g.layers[l][idx - 1]
      let cur = g.layers[l][idx]
      let minSep = 0.5'f32 * (g.nodeWidth[prev] + g.nodeWidth[cur]) + NodeSep
      if g.xCoord[cur] < g.xCoord[prev] + minSep:
        g.xCoord[cur] = g.xCoord[prev] + minSep
