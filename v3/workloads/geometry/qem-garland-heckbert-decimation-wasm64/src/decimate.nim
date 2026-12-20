{.push checks: off.}

import vec3, quadric, mesh, heap

proc countEdgeFaces(m: var QemMesh, a, b: int32): int32 =
  var cnt: int32 = 0
  var cur = m.verts[a].triHead
  while cur >= 0:
    let tid = m.links[cur].triIdx
    if m.tris[tid].alive:
      let tv = m.tris[tid].v
      if tv[0] == b or tv[1] == b or tv[2] == b:
        cnt += 1
    cur = m.links[cur].next
  cnt

proc evalEdgeCost*(m: var QemMesh, eid: int32) =
  let a = m.edges[eid].v0
  let b = m.edges[eid].v1
  let qSum = addQuadric(m.verts[a].q, m.verts[b].q)
  let res = optimalPlacement(qSum, m.verts[a].pos, m.verts[b].pos)
  m.edges[eid].optPos = res.pos
  # Strongly discourage collapsing border vertices away from silhouette boundaries
  var penalty = 0.0
  if m.verts[a].isBorder != m.verts[b].isBorder:
    penalty = 1.0e3
  m.edges[eid].cost = res.cost + penalty

proc registerEdge(m: var QemMesh, a, b: int32): int32 =
  let lo = if a < b: a else: b
  let hi = if a < b: b else: a
  let existing = m.htLookup(lo, hi)
  if existing >= 0 and m.edges[existing].alive:
    return existing
  let eid = m.numEdges
  m.numEdges += 1
  m.edges[eid].v0 = lo
  m.edges[eid].v1 = hi
  m.edges[eid].heapIdx = -1
  m.edges[eid].alive = true
  m.htInsert(lo, hi, eid)
  m.evalEdgeCost(eid)
  m.heapPush(eid)
  eid

proc initQuadricsAndHeap*(m: var QemMesh) =
  # 1. Accumulate area-weighted face plane quadrics at each vertex
  for tid in 0 ..< m.numTris:
    if not m.tris[tid].alive: continue
    let n = m.tris[tid].normal
    let p0 = m.verts[m.tris[tid].v[0]].pos
    let d = -dot(n, p0)
    let w = m.tris[tid].area
    let q = fromPlane(n.x, n.y, n.z, d, w)
    for k in 0 ..< 3:
      m.verts[m.tris[tid].v[k]].q.addInPlace(q)

  # 2. Detect boundary edges & add perpendicular boundary constraint quadrics
  for tid in 0 ..< m.numTris:
    if not m.tris[tid].alive: continue
    let tv = m.tris[tid].v
    for k in 0 ..< 3:
      let a = tv[k]
      let b = tv[(k + 1) mod 3]
      if m.countEdgeFaces(a, b) == 1:
        m.verts[a].isBorder = true
        m.verts[b].isBorder = true
        let edgeDir = m.verts[b].pos - m.verts[a].pos
        let bn = normalize(cross(edgeDir, m.tris[tid].normal))
        let bd = -dot(bn, m.verts[a].pos)
        let bw = lenSq(edgeDir) * 25.0
        let bq = fromPlane(bn.x, bn.y, bn.z, bd, bw)
        m.verts[a].q.addInPlace(bq)
        m.verts[b].q.addInPlace(bq)

  # 3. Register all unique edges into hash table and indexed min-heap
  for tid in 0 ..< m.numTris:
    if not m.tris[tid].alive: continue
    let tv = m.tris[tid].v
    for k in 0 ..< 3:
      discard m.registerEdge(tv[k], tv[(k + 1) mod 3])

# Collects neighbor vertices of `v` into `outNbrs` (returns count)
proc gatherNeighbors(m: var QemMesh, v: int32, outNbrs: var array[128, int32]): int32 =
  var cnt: int32 = 0
  var cur = m.verts[v].triHead
  while cur >= 0:
    let tid = m.links[cur].triIdx
    if m.tris[tid].alive:
      let tv = m.tris[tid].v
      for k in 0 ..< 3:
        let u = tv[k]
        if u != v:
          var seen = false
          for i in 0 ..< cnt:
            if outNbrs[i] == u:
              seen = true
              break
          if not seen and cnt < 128:
            outNbrs[cnt] = u
            cnt += 1
    cur = m.links[cur].next
  cnt

# Link condition & normal-flip safety check before contracting edge (v0, v1) -> optPos
proc canContractEdge(m: var QemMesh, v0, v1: int32, optPos: Vec3): bool =
  var nbr0: array[128, int32]
  var nbr1: array[128, int32]
  let c0 = m.gatherNeighbors(v0, nbr0)
  let c1 = m.gatherNeighbors(v1, nbr1)

  var common: int32 = 0
  for i in 0 ..< c0:
    for j in 0 ..< c1:
      if nbr0[i] == nbr1[j]:
        common += 1
        break

  let sharedFaces = m.countEdgeFaces(v0, v1)
  # Link condition: for manifold mesh, #common neighbors must equal #shared faces (2 interior, 1 border)
  if common != sharedFaces:
    return false

  # Prevent normal flips on surviving triangles around v0 and v1
  for pass in 0 ..< 2:
    let vid = if pass == 0: v0 else: v1
    var cur = m.verts[vid].triHead
    while cur >= 0:
      let tid = m.links[cur].triIdx
      if m.tris[tid].alive:
        let tv = m.tris[tid].v
        let hasOther = (tv[0] == v0 or tv[1] == v0 or tv[2] == v0) and
                       (tv[0] == v1 or tv[1] == v1 or tv[2] == v1)
        if not hasOther:
          let p0 = if tv[0] == vid: optPos else: m.verts[tv[0]].pos
          let p1 = if tv[1] == vid: optPos else: m.verts[tv[1]].pos
          let p2 = if tv[2] == vid: optPos else: m.verts[tv[2]].pos
          let newC = cross(p1 - p0, p2 - p0)
          let newL = length(newC)
          if newL < 1.0e-10:
            return false
          let newN = newC * (1.0 / newL)
          if dot(newN, m.tris[tid].normal) < 0.2:
            return false
      cur = m.links[cur].next
  true

proc contractEdge(m: var QemMesh, eid: int32): bool =
  let v0 = m.edges[eid].v0
  let v1 = m.edges[eid].v1
  if not m.edges[eid].alive or not m.verts[v0].alive or not m.verts[v1].alive or v0 == v1:
    return false

  let optPos = m.edges[eid].optPos
  if not m.canContractEdge(v0, v1, optPos):
    return false

  m.totalCollapseError += m.edges[eid].cost
  m.collapsesDone += 1

  # Mark contracted edge dead and update v0
  m.edges[eid].alive = false
  m.htRemove(v0, v1)
  m.verts[v0].pos = optPos
  m.verts[v0].q.addInPlace(m.verts[v1].q)
  if m.verts[v1].isBorder:
    m.verts[v0].isBorder = true

  # Collect neighbors of v1 before modifying links so we can clean up stale edges
  var v1Nbrs: array[128, int32]
  let nV1Nbrs = m.gatherNeighbors(v1, v1Nbrs)

  # Collect all triangles incident to v1 (fixed buffer to iterate safely while modifying)
  var v1Tris: array[128, int32]
  var nV1Tris: int32 = 0
  var cur = m.verts[v1].triHead
  while cur >= 0 and nV1Tris < 128:
    let tid = m.links[cur].triIdx
    if m.tris[tid].alive:
      v1Tris[nV1Tris] = tid
      nV1Tris += 1
    cur = m.links[cur].next

  # Remove shared triangles & remap v1 -> v0 on remaining triangles
  for i in 0 ..< nV1Tris:
    let tid = v1Tris[i]
    if not m.tris[tid].alive: continue
    let tv = m.tris[tid].v
    let hasV0 = (tv[0] == v0 or tv[1] == v0 or tv[2] == v0)
    if hasV0:
      m.tris[tid].alive = false
      m.activeTris -= 1
      m.unlinkVertTri(tv[0], tid)
      m.unlinkVertTri(tv[1], tid)
      m.unlinkVertTri(tv[2], tid)
    else:
      for k in 0 ..< 3:
        if m.tris[tid].v[k] == v1:
          m.tris[tid].v[k] = v0
      m.unlinkVertTri(v1, tid)
      m.linkVertTri(v0, tid)
      m.updateTriGeom(tid)

  m.verts[v1].alive = false
  m.verts[v1].triHead = -1
  m.activeVerts -= 1

  # Remove edges touching v1 from heap/hash, and ensure merged edges (v0, nbr) exist
  for i in 0 ..< nV1Nbrs:
    let u = v1Nbrs[i]
    let oldEid = m.htLookup(v1, u)
    if oldEid >= 0 and m.edges[oldEid].alive:
      m.edges[oldEid].alive = false
      m.heapRemove(oldEid)
      m.htRemove(v1, u)
    if u != v0 and m.verts[u].alive and m.numEdges < MAX_EDGES - 4:
      let merged = m.htLookup(v0, u)
      if merged < 0 or not m.edges[merged].alive:
        discard m.registerEdge(v0, u)

  # Re-evaluate all edges incident to v0
  var v0Nbrs: array[128, int32]
  let nV0Nbrs = m.gatherNeighbors(v0, v0Nbrs)
  for i in 0 ..< nV0Nbrs:
    let u = v0Nbrs[i]
    let e = m.htLookup(v0, u)
    if e >= 0 and m.edges[e].alive:
      m.evalEdgeCost(e)
      m.heapUpdate(e)

  true

proc simplifyMesh*(m: var QemMesh, targetTris: int32) =
  m.initQuadricsAndHeap()
  var maxAttempts = m.numEdges * 4 + 256
  while m.activeTris > targetTris and m.heapSize > 0 and maxAttempts > 0:
    maxAttempts -= 1
    let eid = m.heapPop()
    if eid < 0:
      break
    if not m.edges[eid].alive:
      continue
    if not m.contractEdge(eid):
      # Re-queue with bumped penalty if still valid, or drop if invalid
      let v0 = m.edges[eid].v0
      let v1 = m.edges[eid].v1
      if m.verts[v0].alive and m.verts[v1].alive and m.edges[eid].cost < 1.0e8:
        m.edges[eid].cost = m.edges[eid].cost * 4.0 + 1.0
        m.heapPush(eid)
      else:
        m.edges[eid].alive = false
        m.htRemove(v0, v1)
