{.push checks: off.}

const
  MaxNodes* = 24
  MaxEdges* = 64
  NumResClasses* = 3  # 0: ALU (2 units), 1: MUL (1 unit), 2: MEM (1 unit)
  MaxII* = 24

type
  LoopOp* = enum
    loLoadA = 0
    loLoadB
    loConst
    loAdd
    loSub
    loMul
    loXor
    loShr
    loStoreOut

  ResClass* = enum
    rcAlu = 0
    rcMul = 1
    rcMem = 2

  DDGNode* = object
    op*: LoopOp
    res*: ResClass
    lat*: int32
    src0*: int32   # -1 if none, else node index
    src1*: int32
    dist0*: int32  # loop-carried distance for src0 (0 = same iter, >=1 = prior iter)
    dist1*: int32
    imm*: int32    # constant / array offset / initial feedback value

  DDGEdge* = object
    u*: int32
    v*: int32
    lat*: int32
    dist*: int32

  LoopDDG* = object
    nNodes*: int32
    nEdges*: int32
    nodes*: array[MaxNodes, DDGNode]
    edges*: array[MaxEdges, DDGEdge]
    resUnits*: array[NumResClasses, int32]
    resMII*: int32
    recMII*: int32
    mii*: int32

proc initDDG*(g: var LoopDDG) =
  g.nNodes = 0
  g.nEdges = 0
  g.resUnits[0] = 2 # 2 ALUs
  g.resUnits[1] = 1 # 1 Multiplier
  g.resUnits[2] = 1 # 1 Load/Store unit
  g.resMII = 1
  g.recMII = 1
  g.mii = 1

proc opResource*(op: LoopOp): tuple[res: ResClass, lat: int32] =
  case op
  of loLoadA, loLoadB, loStoreOut:
    (rcMem, 2'i32)
  of loMul:
    (rcMul, 3'i32)
  of loConst, loAdd, loSub, loXor, loShr:
    (rcAlu, 1'i32)

proc addEdge(g: var LoopDDG, u, v, lat, dist: int32) =
  if u < 0 or v < 0 or g.nEdges >= MaxEdges:
    return
  g.edges[g.nEdges] = DDGEdge(u: u, v: v, lat: lat, dist: dist)
  g.nEdges += 1

proc addNode*(g: var LoopDDG, op: LoopOp, s0, d0, s1, d1, imm: int32): int32 =
  let id = g.nNodes
  if id >= MaxNodes:
    return -1
  let info = opResource(op)
  g.nodes[id] = DDGNode(
    op: op,
    res: info.res,
    lat: info.lat,
    src0: s0,
    src1: s1,
    dist0: d0,
    dist1: d1,
    imm: imm
  )
  g.nNodes += 1
  if s0 >= 0:
    g.addEdge(s0, id, g.nodes[s0].lat, d0)
  if s1 >= 0:
    g.addEdge(s1, id, g.nodes[s1].lat, d1)
  id

proc addExtraDep*(g: var LoopDDG, u, v, lat, dist: int32) =
  g.addEdge(u, v, lat, dist)

# Checks whether `ii` satisfies all recurrence cycles (negative cycle test on weight = lat - dist * ii)
proc isIIFeasibleForRecurrence(g: var LoopDDG, ii: int32): bool =
  var dist: array[MaxNodes, int32]
  for i in 0 ..< g.nNodes:
    dist[i] = 0
  # Longest-path relaxation: sched[v] >= sched[u] + lat - d*ii
  # Equivalent shortest-path on negated edge weight (d*ii - lat): feasible iff no negative cycle!
  for iter in 0 ..< g.nNodes:
    var updated = false
    for e in 0 ..< g.nEdges:
      let ed = g.edges[e]
      let w = ed.dist * ii - ed.lat
      if dist[ed.u] + w < dist[ed.v]:
        dist[ed.v] = dist[ed.u] + w
        updated = true
        if iter == g.nNodes - 1:
          return false
    if not updated:
      break
  true

proc computeMII*(g: var LoopDDG) =
  var counts: array[NumResClasses, int32]
  for i in 0 ..< g.nNodes:
    let r = ord(g.nodes[i].res)
    counts[r] += 1

  var resMII: int32 = 1
  for r in 0 ..< NumResClasses:
    let u = g.resUnits[r]
    let c = (counts[r] + u - 1) div u
    if c > resMII:
      resMII = c
  g.resMII = resMII

  var recMII: int32 = 1
  while recMII < MaxII:
    if g.isIIFeasibleForRecurrence(recMII):
      break
    recMII += 1
  g.recMII = recMII

  g.mii = if resMII > recMII: resMII else: recMII
