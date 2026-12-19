import std/algorithm
import navmesh

type
  PortalEdge* = object
    left*: Vec2
    right*: Vec2
    fromPoly*: int32
    toPoly*: int32

  CorridorResult* = object
    found*: bool
    polyPath*: seq[int32]
    portals*: seq[PortalEdge]
    expandedNodes*: int
    astarCost*: float64

  HeapNode = object
    poly: int32
    f: float64

proc pushHeap(h: var seq[HeapNode], item: HeapNode) =
  h.add(item)
  var i = h.len - 1
  while i > 0:
    let p = (i - 1) shr 1
    if h[p].f <= h[i].f: break
    swap(h[p], h[i])
    i = p

proc popHeap(h: var seq[HeapNode]): HeapNode =
  result = h[0]
  let last = h.pop()
  if h.len > 0:
    h[0] = last
    var i = 0
    while true:
      let l = (i shl 1) + 1
      let r = l + 1
      var smallest = i
      if l < h.len and h[l].f < h[smallest].f: smallest = l
      if r < h.len and h[r].f < h[smallest].f: smallest = r
      if smallest == i: break
      swap(h[i], h[smallest])
      i = smallest

proc findPolyCorridor*(mesh: NavMesh, startPt, goalPt: Vec2, startPoly, goalPoly: int32): CorridorResult =
  if startPoly < 0 or goalPoly < 0:
    return CorridorResult(found: false)

  let n = mesh.polys.len
  var gScore = newSeq[float64](n)
  var parent = newSeq[int32](n)
  var parentEdge = newSeq[int32](n)
  var closed = newSeq[bool](n)
  var entryPt = newSeq[Vec2](n)

  for i in 0 ..< n:
    gScore[i] = 1e30
    parent[i] = -1'i32
    parentEdge[i] = -1'i32

  gScore[startPoly] = 0.0
  entryPt[startPoly] = startPt

  var open: seq[HeapNode]
  pushHeap(open, HeapNode(poly: startPoly, f: 0.75 * vDist(startPt, goalPt)))

  var expanded = 0
  var found = false

  while open.len > 0:
    let cur = popHeap(open)
    let u = cur.poly
    if closed[u]: continue
    closed[u] = true
    expanded += 1

    if u == goalPoly:
      found = true
      break

    let nu = mesh.polys[u].verts.len
    let uPos = entryPt[u]
    let uCost = mesh.polys[u].cost

    for ei in 0 ..< nu:
      let v = mesh.polys[u].neighbors[ei]
      if v < 0 or closed[v]: continue
      let a = mesh.verts[mesh.polys[u].verts[ei]]
      let b = mesh.verts[mesh.polys[u].verts[(ei + 1) mod nu]]
      let mid = Vec2(x: 0.5 * (a.x + b.x), y: 0.5 * (a.y + b.y))
      let stepCost = vDist(uPos, mid) * 0.5 * (uCost + mesh.polys[v].cost)
      let candG = gScore[u] + stepCost
      if candG < gScore[v]:
        gScore[v] = candG
        parent[v] = u
        parentEdge[v] = int32(ei)
        entryPt[v] = mid
        let h = 0.75 * vDist(mid, goalPt)
        pushHeap(open, HeapNode(poly: v, f: candG + h))

  if not found:
    return CorridorResult(found: false, expandedNodes: expanded)

  var revPolys: seq[int32]
  var revEdges: seq[int32]
  var cur = goalPoly
  while cur >= 0:
    revPolys.add(cur)
    if parent[cur] >= 0:
      revEdges.add(parentEdge[cur])
    cur = parent[cur]

  revPolys.reverse()
  revEdges.reverse()

  # Extract ordered portal edges with exact CCW Left/Right orientation
  # Edge ei of CCW poly u goes A -> B; crossing out of u means B is LEFT, A is RIGHT.
  var portals = newSeqOfCap[PortalEdge](revEdges.len + 2)
  for idx, u in revPolys:
    if idx == revPolys.len - 1: break
    let ei = revEdges[idx]
    let nu = mesh.polys[u].verts.len
    let rightV = mesh.verts[mesh.polys[u].verts[ei]]
    let leftV = mesh.verts[mesh.polys[u].verts[(ei + 1) mod nu]]
    portals.add(PortalEdge(
      left: leftV,
      right: rightV,
      fromPoly: u,
      toPoly: revPolys[idx + 1]
    ))

  CorridorResult(
    found: true,
    polyPath: revPolys,
    portals: portals,
    expandedNodes: expanded,
    astarCost: gScore[goalPoly]
  )
