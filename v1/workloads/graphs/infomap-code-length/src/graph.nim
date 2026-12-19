{.push checks: off.}

import mathdet

const
  MaxNodes* = 320
  MaxEdges* = 4096

type
  DirEdge* = object
    u*: int32
    v*: int32
    w*: float64

  FlowGraph* = object
    n*: int32
    m*: int32
    totalNodes*: int32
    # Forward CSR (u -> v)
    fwdRow*: array[MaxNodes + 1, int32]
    fwdCol*: array[MaxEdges, int32]
    fwdVal*: array[MaxEdges, float64]
    # Reverse CSR (v <- u) for O(deg) incoming flow queries
    revRow*: array[MaxNodes + 1, int32]
    revCol*: array[MaxEdges, int32]
    revVal*: array[MaxEdges, float64]
    # Per-node flow attributes
    nodeFlow*: array[MaxNodes, float64]
    nodeCount*: array[MaxNodes, int32]
    nodeDangling*: array[MaxNodes, float64]
    nodeSelfFlow*: array[MaxNodes, float64]
    outStrength*: array[MaxNodes, float64]
    isDangling*: array[MaxNodes, uint8]

proc buildCsr*(g: var FlowGraph, n: int32, edges: openArray[DirEdge], ec: int32) =
  g.n = n
  g.m = ec
  g.totalNodes = n
  for i in 0 .. n:
    g.fwdRow[i] = 0
    g.revRow[i] = 0
  for i in 0 ..< n:
    g.outStrength[i] = 0.0
    g.nodeFlow[i] = 0.0
    g.nodeCount[i] = 1
    g.nodeDangling[i] = 0.0
    g.nodeSelfFlow[i] = 0.0
    g.isDangling[i] = 0

  for i in 0 ..< ec:
    let u = edges[i].u
    let v = edges[i].v
    inc g.fwdRow[u + 1]
    inc g.revRow[v + 1]
    g.outStrength[u] += edges[i].w

  for i in 0 ..< n:
    g.fwdRow[i + 1] += g.fwdRow[i]
    g.revRow[i + 1] += g.revRow[i]
    if g.outStrength[i] <= 1e-18:
      g.isDangling[i] = 1

  var fwdPos: array[MaxNodes, int32]
  var revPos: array[MaxNodes, int32]
  for i in 0 ..< n:
    fwdPos[i] = g.fwdRow[i]
    revPos[i] = g.revRow[i]

  for i in 0 ..< ec:
    let u = edges[i].u
    let v = edges[i].v
    let w = edges[i].w
    let fp = fwdPos[u]
    g.fwdCol[fp] = v
    g.fwdVal[fp] = w
    fwdPos[u] = fp + 1

    let rp = revPos[v]
    g.revCol[rp] = u
    g.revVal[rp] = w
    revPos[v] = rp + 1

proc addEdgeSafe(edges: var array[MaxEdges, DirEdge], ec: var int32, u, v: int32, w: float64) {.inline.} =
  if ec < MaxEdges and u != v and w > 0.0:
    edges[ec] = DirEdge(u: u, v: v, w: w)
    inc ec

proc generateBlockFlowNetwork*(g: var FlowGraph, edges: var array[MaxEdges, DirEdge], n, numClusters: int32, seed: uint64) =
  var rng = seed
  var ec: int32 = 0
  let perClust = n div numClusters

  for u in 0 ..< n:
    var cu = u div perClust
    if cu >= numClusters: cu = numClusters - 1
    let cStart = cu * perClust
    let cEnd = if cu + 1 == numClusters: n else: (cu + 1) * perClust
    let cSpan = cEnd - cStart

    # Directed cyclic backbone inside each community to create strong modular flow traps
    let nextIn = cStart + ((u - cStart + 1) mod cSpan)
    addEdgeSafe(edges, ec, u, nextIn, 3.0)

    # Dense intra-cluster random-walk links
    let intraDeg = 5 + int32(splitmix64(rng) mod 4'u64)
    for k in 0 ..< intraDeg:
      let v = cStart + int32(splitmix64(rng) mod uint64(cSpan))
      let w = 1.0 + float64(splitmix64(rng) and 3'u64) * 0.5
      addEdgeSafe(edges, ec, u, v, w)

    # Sparse inter-cluster bridge (1 out of 5 nodes bridges to adjacent cluster)
    if (u mod 5) == 0:
      let nextClust = (cu + 1) mod numClusters
      let ncStart = nextClust * perClust
      let ncEnd = if nextClust + 1 == numClusters: n else: (nextClust + 1) * perClust
      let v = ncStart + int32(splitmix64(rng) mod uint64(ncEnd - ncStart))
      addEdgeSafe(edges, ec, u, v, 0.35)

    # Occasional weak long-range jump
    if (u mod 17) == 0:
      let v = int32(splitmix64(rng) mod uint64(n))
      addEdgeSafe(edges, ec, u, v, 0.2)

  buildCsr(g, n, edges, ec)

proc generateHierarchicalFlowNetwork*(g: var FlowGraph, edges: var array[MaxEdges, DirEdge], n: int32, seed: uint64) =
  ## Two-level hierarchical community flow: 4 macro-regions x 4 micro-communities
  var rng = seed
  var ec: int32 = 0
  let microCount = 16'i32
  let perMicro = n div microCount

  for u in 0 ..< n:
    var mu = u div perMicro
    if mu >= microCount: mu = microCount - 1
    let macroId = mu div 4
    let mStart = mu * perMicro
    let mEnd = if mu + 1 == microCount: n else: (mu + 1) * perMicro
    let mSpan = mEnd - mStart

    # Strong intra-micro flow
    for k in 0 ..< 6:
      let v = mStart + int32(splitmix64(rng) mod uint64(mSpan))
      addEdgeSafe(edges, ec, u, v, 2.5)

    # Medium intra-macro flow
    if (u mod 3) == 0:
      let peerMicro = macroId * 4 + int32(splitmix64(rng) mod 4'u64)
      let pStart = peerMicro * perMicro
      let pEnd = if peerMicro + 1 == microCount: n else: (peerMicro + 1) * perMicro
      let v = pStart + int32(splitmix64(rng) mod uint64(pEnd - pStart))
      addEdgeSafe(edges, ec, u, v, 0.6)

    # Weak inter-macro flow (leaving some nodes with asymmetric out/in degrees)
    if (u mod 11) == 0:
      let v = int32(splitmix64(rng) mod uint64(n))
      addEdgeSafe(edges, ec, u, v, 0.15)

  buildCsr(g, n, edges, ec)
