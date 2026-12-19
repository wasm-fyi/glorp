{.push checks: off.}

import s2cell

type
  S2Cap* = object
    axis*: S2Point
    chord2*: float64 # 2 * (1 - cos(theta)) = ||p - axis||^2

  S2Poly* = object
    verts*: array[8, S2Point]
    nVerts*: int32

  CoverCandidate* = object
    id*: S2CellId
    priority*: int32
    terminal*: bool

  CoverQueue* = object
    data*: array[256, CoverCandidate]
    len*: int32

  CellUnion* = object
    cells*: array[128, S2CellId]
    len*: int32

proc capFromAngleDeg*(axis: S2Point, angleDeg: float64): S2Cap =
  const degToRad = 3.14159265358979323846 / 180.0
  let r = angleDeg * degToRad
  let s = c_sin(0.5 * r)
  S2Cap(axis: normalize(axis), chord2: 4.0 * s * s)

proc capContains*(cap: S2Cap, p: S2Point): bool {.inline.} =
  chordDist2(cap.axis, p) <= cap.chord2

proc clamp01(x: float64): float64 {.inline.} =
  if x < 0.0: 0.0
  elif x > 1.0: 1.0
  else: x

# Minimum squared distance from point P to geodesic arc AB on unit sphere.
proc pointToArcChord2(p, a, b: S2Point): float64 =
  let ab = S2Point(x: b.x - a.x, y: b.y - a.y, z: b.z - a.z)
  let ap = S2Point(x: p.x - a.x, y: p.y - a.y, z: p.z - a.z)
  let d = norm2(ab)
  if d < 1e-18:
    return chordDist2(p, a)
  let t = clamp01(dot(ap, ab) / d)
  let proj = normalize(S2Point(x: a.x + t * ab.x, y: a.y + t * ab.y, z: a.z + t * ab.z))
  chordDist2(p, proj)

proc cellContainsPoint(id: S2CellId, p: S2Point): bool =
  let f = id.face()
  let (_, u0, v0, u1, v1) = getBoundUV(id)
  let (pf, pu, pv) = xyzToFaceUV(p)
  if pf != f:
    return false
  pu >= u0 and pu <= u1 and pv >= v0 and pv <= v1

proc capContainsCell*(cap: S2Cap, id: S2CellId): bool =
  let verts = getVertices(id)
  for k in 0 ..< 4:
    if chordDist2(cap.axis, verts[k]) > cap.chord2:
      return false
  true

proc capMayIntersectCell*(cap: S2Cap, id: S2CellId): bool =
  if cellContainsPoint(id, cap.axis):
    return true
  let verts = getVertices(id)
  for k in 0 ..< 4:
    if chordDist2(cap.axis, verts[k]) <= cap.chord2:
      return true
    let nxt = (k + 1) and 3
    if pointToArcChord2(cap.axis, verts[k], verts[nxt]) <= cap.chord2:
      return true
  false

# Convex spherical polygon (counter-clockwise vertices) containment via edge half-space tests
proc polyContains*(poly: S2Poly, p: S2Point): bool =
  for i in 0 ..< poly.nVerts:
    let a = poly.verts[i]
    let b = poly.verts[(i + 1) mod poly.nVerts]
    let n = cross(a, b)
    if dot(n, p) < -1e-12:
      return false
  true

proc polyContainsCell*(poly: S2Poly, id: S2CellId): bool =
  let verts = getVertices(id)
  for k in 0 ..< 4:
    if not polyContains(poly, verts[k]):
      return false
  true

proc segmentsIntersectSphere(a, b, c, d: S2Point): bool =
  let n1 = cross(a, b)
  let n2 = cross(c, d)
  let d1 = dot(n1, c)
  let d2 = dot(n1, d)
  if (d1 > 0.0 and d2 > 0.0) or (d1 < 0.0 and d2 < 0.0):
    return false
  let d3 = dot(n2, a)
  let d4 = dot(n2, b)
  if (d3 > 0.0 and d4 > 0.0) or (d3 < 0.0 and d4 < 0.0):
    return false
  # Ensure same hemisphere
  let mid1 = S2Point(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)
  let mid2 = S2Point(x: c.x + d.x, y: c.y + d.y, z: c.z + d.z)
  dot(mid1, mid2) > 0.0

proc polyMayIntersectCell*(poly: S2Poly, id: S2CellId): bool =
  let verts = getVertices(id)
  for k in 0 ..< 4:
    if polyContains(poly, verts[k]):
      return true
  for i in 0 ..< poly.nVerts:
    if cellContainsPoint(id, poly.verts[i]):
      return true
  for i in 0 ..< poly.nVerts:
    let a = poly.verts[i]
    let b = poly.verts[(i + 1) mod poly.nVerts]
    for k in 0 ..< 4:
      let c = verts[k]
      let d = verts[(k + 1) and 3]
      if segmentsIntersectSphere(a, b, c, d):
        return true
  false

# Binary Max-Heap priority queue operations
proc heapPush*(q: var CoverQueue, cand: CoverCandidate) =
  if q.len >= 256:
    return
  var i = q.len
  q.data[i] = cand
  q.len += 1
  while i > 0:
    let p = (i - 1) shr 1
    if q.data[p].priority >= q.data[i].priority:
      break
    let tmp = q.data[p]
    q.data[p] = q.data[i]
    q.data[i] = tmp
    i = p

proc heapPop*(q: var CoverQueue): CoverCandidate =
  let top = q.data[0]
  q.len -= 1
  if q.len > 0:
    q.data[0] = q.data[q.len]
    var i = 0'i32
    while true:
      let l = 2 * i + 1
      let r = l + 1
      var best = i
      if l < q.len and q.data[l].priority > q.data[best].priority:
        best = l
      if r < q.len and q.data[r].priority > q.data[best].priority:
        best = r
      if best == i:
        break
      let tmp = q.data[i]
      q.data[i] = q.data[best]
      q.data[best] = tmp
      i = best
  top

proc sortAndNormalize*(cu: var CellUnion) =
  # Insertion sort by CellId
  for i in 1 ..< cu.len:
    let key = cu.cells[i]
    var j = i
    while j > 0 and cu.cells[j - 1] > key:
      cu.cells[j] = cu.cells[j - 1]
      j -= 1
    cu.cells[j] = key

  # Remove contained duplicates & merge 4 siblings
  var outLen = 0'i32
  for i in 0 ..< cu.len:
    let c = cu.cells[i]
    if outLen > 0 and cu.cells[outLen - 1].contains(c):
      continue
    while outLen > 0 and c.contains(cu.cells[outLen - 1]):
      outLen -= 1
    cu.cells[outLen] = c
    outLen += 1
    # Merge 4 siblings recursively
    while outLen >= 4:
      let a = cu.cells[outLen - 4]
      let b = cu.cells[outLen - 3]
      let cc = cu.cells[outLen - 2]
      let d = cu.cells[outLen - 1]
      let lvl = a.level()
      if lvl > 0 and b.level() == lvl and cc.level() == lvl and d.level() == lvl:
        let p = a.parent(lvl - 1)
        if b.parent(lvl - 1) == p and cc.parent(lvl - 1) == p and d.parent(lvl - 1) == p:
          outLen -= 4
          cu.cells[outLen] = p
          outLen += 1
          continue
      break
  cu.len = outLen

proc coverCap*(cap: S2Cap, minLevel, maxLevel, maxCells: int32): CellUnion =
  var q: CoverQueue
  q.len = 0
  var res: CellUnion
  res.len = 0

  for f in 0'i32 ..< 6'i32:
    let fid = fromFace(f)
    if capMayIntersectCell(cap, fid):
      let term = capContainsCell(cap, fid) and (0 >= minLevel)
      let prio = if term: -1000 else: (maxLevel - 0) * 16 + 4
      heapPush(q, CoverCandidate(id: fid, priority: prio, terminal: term))

  while q.len > 0 and (res.len + q.len < maxCells or q.data[0].id.level() < minLevel):
    let top = heapPop(q)
    if top.terminal or top.id.level() >= maxLevel:
      if res.len < 128:
        res.cells[res.len] = top.id
        res.len += 1
      continue
    var activeChildren = 0'i32
    var childBuf: array[4, CoverCandidate]
    for pos in 0'i32 ..< 4'i32:
      let cid = top.id.child(pos)
      if capMayIntersectCell(cap, cid):
        let lvl = cid.level()
        let term = (lvl >= maxLevel) or (lvl >= minLevel and capContainsCell(cap, cid))
        let prio = (maxLevel - lvl) * 16 + (if term: 0 else: 4)
        childBuf[activeChildren] = CoverCandidate(id: cid, priority: prio, terminal: term)
        activeChildren += 1
    if activeChildren == 0:
      continue
    for k in 0 ..< activeChildren:
      heapPush(q, childBuf[k])

  while q.len > 0 and res.len < 128:
    let top = heapPop(q)
    res.cells[res.len] = top.id
    res.len += 1

  sortAndNormalize(res)
  res

proc coverPoly*(poly: S2Poly, minLevel, maxLevel, maxCells: int32): CellUnion =
  var q: CoverQueue
  q.len = 0
  var res: CellUnion
  res.len = 0

  for f in 0'i32 ..< 6'i32:
    let fid = fromFace(f)
    if polyMayIntersectCell(poly, fid):
      let term = polyContainsCell(poly, fid) and (0 >= minLevel)
      let prio = if term: -1000 else: (maxLevel - 0) * 16 + 4
      heapPush(q, CoverCandidate(id: fid, priority: prio, terminal: term))

  while q.len > 0 and (res.len + q.len < maxCells or q.data[0].id.level() < minLevel):
    let top = heapPop(q)
    if top.terminal or top.id.level() >= maxLevel:
      if res.len < 128:
        res.cells[res.len] = top.id
        res.len += 1
      continue
    var activeChildren = 0'i32
    var childBuf: array[4, CoverCandidate]
    for pos in 0'i32 ..< 4'i32:
      let cid = top.id.child(pos)
      if polyMayIntersectCell(poly, cid):
        let lvl = cid.level()
        let term = (lvl >= maxLevel) or (lvl >= minLevel and polyContainsCell(poly, cid))
        let prio = (maxLevel - lvl) * 16 + (if term: 0 else: 4)
        childBuf[activeChildren] = CoverCandidate(id: cid, priority: prio, terminal: term)
        activeChildren += 1
    if activeChildren == 0:
      continue
    for k in 0 ..< activeChildren:
      heapPush(q, childBuf[k])

  while q.len > 0 and res.len < 128:
    let top = heapPop(q)
    res.cells[res.len] = top.id
    res.len += 1

  sortAndNormalize(res)
  res
