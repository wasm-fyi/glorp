const
  MaxNodes* = 640
  MaxEdges* = 2048
  MaxLayers* = 64
  MaxPerLayer* = 128

type
  Edge* = object
    u*: int32
    v*: int32
    reversed*: bool
    active*: bool

  DagGraph* = object
    origNodes*: int32
    numNodes*: int32
    numEdges*: int32
    numLayers*: int32
    edges*: array[MaxEdges, Edge]
    isDummy*: array[MaxNodes, bool]
    layer*: array[MaxNodes, int32]
    orderInLayer*: array[MaxNodes, int32]
    layerCounts*: array[MaxLayers, int32]
    layers*: array[MaxLayers, array[MaxPerLayer, int32]]
    outCount*: array[MaxNodes, int32]
    inCount*: array[MaxNodes, int32]
    outStart*: array[MaxNodes, int32]
    inStart*: array[MaxNodes, int32]
    outAdj*: array[MaxEdges, int32] # stores target node
    inAdj*: array[MaxEdges, int32]  # stores source node
    xCoord*: array[MaxNodes, float32]
    nodeWidth*: array[MaxNodes, float32]

proc initDag*(g: var DagGraph, n: int32) =
  g.origNodes = n
  g.numNodes = n
  g.numEdges = 0
  g.numLayers = 0
  for i in 0..<MaxNodes:
    g.isDummy[i] = false
    g.layer[i] = 0
    g.orderInLayer[i] = 0
    g.outCount[i] = 0
    g.inCount[i] = 0
    g.xCoord[i] = 0.0'f32
    g.nodeWidth[i] = if i < n: 24.0'f32 else: 4.0'f32
  for l in 0..<MaxLayers:
    g.layerCounts[l] = 0

proc addEdge*(g: var DagGraph, u, v: int32) =
  if u == v or g.numEdges >= MaxEdges:
    return
  let idx = g.numEdges
  g.edges[idx] = Edge(u: u, v: v, reversed: false, active: true)
  inc g.numEdges

proc rebuildAdjacency*(g: var DagGraph) =
  for i in 0..<g.numNodes:
    g.outCount[i] = 0
    g.inCount[i] = 0
  for e in 0..<g.numEdges:
    if g.edges[e].active:
      inc g.outCount[g.edges[e].u]
      inc g.inCount[g.edges[e].v]

  var oOff = 0'i32
  var iOff = 0'i32
  for i in 0..<g.numNodes:
    g.outStart[i] = oOff
    oOff += g.outCount[i]
    g.outCount[i] = 0
    g.inStart[i] = iOff
    iOff += g.inCount[i]
    g.inCount[i] = 0

  for e in 0..<g.numEdges:
    if g.edges[e].active:
      let u = g.edges[e].u
      let v = g.edges[e].v
      g.outAdj[g.outStart[u] + g.outCount[u]] = v
      inc g.outCount[u]
      g.inAdj[g.inStart[v] + g.inCount[v]] = u
      inc g.inCount[v]
