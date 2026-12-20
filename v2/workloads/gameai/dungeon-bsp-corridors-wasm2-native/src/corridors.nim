import bsp

type
  Edge* = object
    u*, v*: int32
    distSq*: int64

  Triangle = object
    a*, b*, c*: int32
    bad*: bool

  TriEdge = object
    u*, v*: int32

  Pt = object
    x*, y*: float64

proc inCircumcircle(p, a, b, c: Pt): bool =
  let ax = a.x - p.x
  let ay = a.y - p.y
  let bx = b.x - p.x
  let by = b.y - p.y
  let cx = c.x - p.x
  let cy = c.y - p.y

  let det =
    (ax * ax + ay * ay) * (bx * cy - cx * by) -
    (bx * bx + by * by) * (ax * cy - cx * ay) +
    (cx * cx + cy * cy) * (ax * by - bx * ay)

  # Orient triangle (a,b,c) sign so CCW / CW both work accurately
  let orient = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
  if orient >= 0.0:
    return det > 1e-6
  return det < -1e-6

proc buildDelaunayEdges(rooms: seq[Room]): seq[Edge] =
  let n = rooms.len
  if n < 2:
    return @[]

  var pts = newSeq[Pt](n + 3)
  for i in 0 ..< n:
    pts[i] = Pt(x: float64(rooms[i].cx) + float64(i) * 1e-4, y: float64(rooms[i].cy) + float64(i) * 7e-5)

  # Super-triangle enclosing the dungeon
  pts[n]     = Pt(x: -500.0, y: -500.0)
  pts[n + 1] = Pt(x: 1500.0, y: -500.0)
  pts[n + 2] = Pt(x: 40.0,   y: 1500.0)

  var tris = @[Triangle(a: int32(n), b: int32(n + 1), c: int32(n + 2), bad: false)]

  for i in 0 ..< n:
    let p = pts[i]
    var poly: seq[TriEdge]
    for tIdx in 0 ..< tris.len:
      tris[tIdx].bad = false
      if inCircumcircle(p, pts[tris[tIdx].a], pts[tris[tIdx].b], pts[tris[tIdx].c]):
        tris[tIdx].bad = true
        let t = tris[tIdx]
        poly.add(TriEdge(u: t.a, v: t.b))
        poly.add(TriEdge(u: t.b, v: t.c))
        poly.add(TriEdge(u: t.c, v: t.a))

    # Remove bad triangles
    var writeIdx = 0
    for tIdx in 0 ..< tris.len:
      if not tris[tIdx].bad:
        tris[writeIdx] = tris[tIdx]
        inc(writeIdx)
    tris.setLen(writeIdx)

    # Keep only unique boundary edges of polygonal hole
    for e1 in 0 ..< poly.len:
      var shared = false
      let a = poly[e1]
      for e2 in 0 ..< poly.len:
        if e1 == e2: continue
        let b = poly[e2]
        if (a.u == b.u and a.v == b.v) or (a.u == b.v and a.v == b.u):
          shared = true
          break
      if not shared:
        tris.add(Triangle(a: a.u, b: a.v, c: int32(i), bad: false))

  # Extract unique room-to-room edges
  var edges: seq[Edge]
  for t in tris:
    if t.a >= n or t.b >= n or t.c >= n:
      continue
    let pairs = [(t.a, t.b), (t.b, t.c), (t.c, t.a)]
    for (u0, v0) in pairs:
      let u = min(u0, v0)
      let v = max(u0, v0)
      var exists = false
      for e in edges:
        if e.u == u and e.v == v:
          exists = true
          break
      if not exists:
        let dx = int64(rooms[u].cx - rooms[v].cx)
        let dy = int64(rooms[u].cy - rooms[v].cy)
        edges.add(Edge(u: u, v: v, distSq: dx * dx + dy * dy))

  # Fallback complete-graph safety if degenerate collinear points left < n-1 edges
  if edges.len < n - 1:
    for u in 0'i32 ..< int32(n):
      for v in u + 1 ..< int32(n):
        let dx = int64(rooms[u].cx - rooms[v].cx)
        let dy = int64(rooms[u].cy - rooms[v].cy)
        edges.add(Edge(u: u, v: v, distSq: dx * dx + dy * dy))

  result = edges

proc sortEdgesByDist(edges: var seq[Edge]) =
  for i in 1 ..< edges.len:
    let key = edges[i]
    var j = i - 1
    while j >= 0 and edges[j].distSq > key.distSq:
      edges[j + 1] = edges[j]
      dec(j)
    edges[j + 1] = key

proc findRoot(parent: var seq[int32]; x: int32): int32 =
  var r = x
  while parent[r] != r:
    parent[r] = parent[parent[r]]
    r = parent[r]
  result = r

proc carveHLine(m: var DungeonMap; x0, x1, y: int32) =
  let a = min(x0, x1)
  let b = max(x0, x1)
  for x in a .. b:
    if m.getTile(x, y) == tkWall:
      m.setTile(x, y, tkCorridor)

proc carveVLine(m: var DungeonMap; y0, y1, x: int32) =
  let a = min(y0, y1)
  let b = max(y0, y1)
  for y in a .. b:
    if m.getTile(x, y) == tkWall:
      m.setTile(x, y, tkCorridor)

proc carveLCorridor(m: var DungeonMap; x1, y1, x2, y2: int32; horizFirst: bool) =
  if horizFirst:
    m.carveHLine(x1, x2, y1)
    m.carveVLine(y1, y2, x2)
  else:
    m.carveVLine(y1, y2, x1)
    m.carveHLine(x1, x2, y2)

proc placeDoors(m: var DungeonMap) =
  var doors = 0'i32
  for y in 1'i32 ..< m.h - 1:
    for x in 1'i32 ..< m.w - 1:
      if m.getTile(x, y) != tkCorridor:
        continue
      let n = m.getTile(x, y - 1)
      let s = m.getTile(x, y + 1)
      let w = m.getTile(x - 1, y)
      let e = m.getTile(x + 1, y)

      let touchesRoom = (n == tkRoomFloor or s == tkRoomFloor or w == tkRoomFloor or e == tkRoomFloor)
      if not touchesRoom:
        continue

      let horizChoke = (n == tkWall and s == tkWall and w != tkWall and e != tkWall)
      let vertChoke = (w == tkWall and e == tkWall and n != tkWall and s != tkWall)
      let noAdjDoor = (n != tkDoor and s != tkDoor and w != tkDoor and e != tkDoor)

      if (horizChoke or vertChoke) and noAdjDoor:
        m.setTile(x, y, tkDoor)
        inc(doors)
  m.doorCount = doors

proc linkRoomsWithMstAndLoops*(m: var DungeonMap; rng: var Rng): tuple[mstEdges, loopEdges: int32, totalCost: int64] =
  let n = m.rooms.len
  if n < 2:
    return (0'i32, 0'i32, 0'i64)

  var edges = buildDelaunayEdges(m.rooms)
  sortEdgesByDist(edges)

  var parent = newSeq[int32](n)
  for i in 0 ..< n:
    parent[i] = int32(i)

  var mstEdges = 0'i32
  var loopEdges = 0'i32
  var totalCost = 0'i64

  for e in edges:
    let ru = findRoot(parent, e.u)
    let rv = findRoot(parent, e.v)
    let ra = m.rooms[e.u]
    let rb = m.rooms[e.v]
    let horizFirst = (rng.nextU64() and 1) == 0

    if ru != rv:
      parent[ru] = rv
      m.carveLCorridor(ra.cx, ra.cy, rb.cx, rb.cy, horizFirst)
      inc(mstEdges)
      totalCost += e.distSq
    elif (rng.nextU64() mod 100) < 18:
      m.carveLCorridor(ra.cx, ra.cy, rb.cx, rb.cy, horizFirst)
      inc(loopEdges)

  # Place stairs in farthest room pair by index (first and last leaf rooms)
  let rStart = m.rooms[0]
  let rEnd = m.rooms[n - 1]
  m.setTile(rStart.cx, rStart.cy, tkStairsUp)
  m.setTile(rEnd.cx, rEnd.cy, tkStairsDown)
  m.placeDoors()

  result = (mstEdges, loopEdges, totalCost)

proc verifyAllRoomsConnected*(m: DungeonMap): bool =
  if m.rooms.len == 0:
    return false
  let total = int(m.w * m.h)
  var visited = newSeq[bool](total)
  var queue = newSeqOfCap[int32](1024)

  let startCell = m.rooms[0].cy * m.w + m.rooms[0].cx
  visited[startCell] = true
  queue.add(startCell)

  var head = 0
  let dx = [1'i32, -1, 0, 0]
  let dy = [0'i32, 0, 1, -1]
  while head < queue.len:
    let cur = queue[head]
    inc(head)
    let cx = cur mod m.w
    let cy = cur div m.w
    for k in 0 ..< 4:
      let nx = cx + dx[k]
      let ny = cy + dy[k]
      if nx < 0 or nx >= m.w or ny < 0 or ny >= m.h:
        continue
      let nid = ny * m.w + nx
      if visited[nid] or m.tiles[nid] == uint8(ord(tkWall)):
        continue
      visited[nid] = true
      queue.add(nid)

  for r in m.rooms:
    if not visited[r.cy * m.w + r.cx]:
      return false
  result = true
