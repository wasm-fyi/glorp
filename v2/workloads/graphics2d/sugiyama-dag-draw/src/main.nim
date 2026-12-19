import dag, layering, brandes_kopf

var gGraph: DagGraph

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for i in 0..<8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  return x

proc xorshift64(s: var uint64): uint64 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  return x

proc buildCyclicCallGraph(g: var DagGraph) =
  initDag(g, 36)
  # Forward hierarchical calls + back-edges (recursion/callbacks)
  for i in 0..<35:
    addEdge(g, int32(i), int32(i + 1))
    if i + 3 < 36: addEdge(g, int32(i), int32(i + 3))
    if (i and 3) == 0 and i + 7 < 36: addEdge(g, int32(i), int32(i + 7))
  # Inject back-edges forming cycles to exercise cycle breaking
  addEdge(g, 14, 3)
  addEdge(g, 25, 11)
  addEdge(g, 33, 18)
  addEdge(g, 35, 0)

proc buildSsaCfgGraph(g: var DagGraph) =
  initDag(g, 48)
  for b in 0..<11:
    let base = int32(b * 4)
    addEdge(g, base, base + 1)
    addEdge(g, base, base + 2)
    addEdge(g, base + 1, base + 3)
    addEdge(g, base + 2, base + 3)
    if base + 4 < 48:
      addEdge(g, base + 3, base + 4)
    if base + 8 < 48:
      addEdge(g, base, base + 8) # long bypass spanning multiple layers
    if b > 1 and (b mod 3 == 0):
      addEdge(g, base + 3, base - 4) # loop back-edge

proc buildRandomLayeredGraph(g: var DagGraph, n: int32, seedIn: uint64) =
  initDag(g, n)
  var rng = seedIn
  for i in 0..<(n - 1):
    let fan = 1 + int(xorshift64(rng) mod 3'u64)
    for f in 0..<fan:
      let span = 1 + int(xorshift64(rng) mod 8'u64)
      let j = int(i) + span
      if j < int(n):
        addEdge(g, int32(i), int32(j))
    if (xorshift64(rng) and 15'u64) == 0'u64 and i > 4:
      let back = int32(xorshift64(rng) mod uint64(i))
      addEdge(g, i, back)

proc verifyLayout(g: DagGraph): bool =
  # Verify proper layering (every active edge spans exactly 1 layer)
  for e in 0..<g.numEdges:
    if g.edges[e].active:
      let lu = g.layer[g.edges[e].u]
      let lv = g.layer[g.edges[e].v]
      if lv != lu + 1:
        return false

  # Verify no horizontal overlaps on any layer
  for l in 0..<g.numLayers:
    let cnt = g.layerCounts[l]
    for i in 1..<cnt:
      let prev = g.layers[l][i - 1]
      let cur = g.layers[l][i]
      if g.xCoord[cur] <= g.xCoord[prev] + 1.0'f32:
        return false
  return true

proc benchmark*(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64

  for caseIdx in 0..<4:
    case caseIdx
    of 0: buildCyclicCallGraph(gGraph)
    of 1: buildSsaCfgGraph(gGraph)
    of 2: buildRandomLayeredGraph(gGraph, 56, 0x243F6A8885A308D3'u64)
    else: buildRandomLayeredGraph(gGraph, 72, 0x13198A2E03707344'u64)

    let revs = breakCycles(gGraph)
    assignLayersAndDummies(gGraph)
    let (cInit, cBest) = minimizeCrossings(gGraph)
    computeBrandesKopf(gGraph)

    if not verifyLayout(gGraph):
      return 0xDEAD0001'u64 or uint64(caseIdx)

    h = fnv1a64(h, uint64(revs))
    h = fnv1a64(h, uint64(gGraph.numNodes))
    h = fnv1a64(h, uint64(gGraph.numLayers))
    h = fnv1a64(h, uint64(cInit))
    h = fnv1a64(h, uint64(cBest))

    for i in 0..<gGraph.numNodes:
      h = fnv1a64(h, uint64(gGraph.layer[i]))
      h = fnv1a64(h, uint64(gGraph.orderInLayer[i]))
      let qx = int64(gGraph.xCoord[i] * 100.0'f32)
      h = fnv1a64(h, cast[uint64](qx))

  return h
