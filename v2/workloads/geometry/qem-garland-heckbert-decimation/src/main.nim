{.push checks: off.}

import vec3, mesh, decimate, corpus

proc glorp_heap_reset() {.importc: "glorp_heap_reset".}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantizeF64(v, scale: float64): uint64 {.inline.} =
  let s = v * scale
  let clamped = if s < -1.0e9: -1.0e9 elif s > 1.0e9: 1.0e9 else: s
  cast[uint64](int64(clamped))

# Verifies topological Euler characteristic V - E + F and computes area + signed volume
proc verifyMeshTopology(m: var QemMesh): tuple[ok: bool, euler: int32, area: float64, vol: float64] =
  var edgeKeys: array[MAX_EDGES, uint64]
  var nUnique: int32 = 0
  var area = 0.0
  var vol6 = 0.0

  for tid in 0 ..< m.numTris:
    if not m.tris[tid].alive: continue
    let tv = m.tris[tid].v
    let p0 = m.verts[tv[0]].pos
    let p1 = m.verts[tv[1]].pos
    let p2 = m.verts[tv[2]].pos
    area += m.tris[tid].area
    vol6 += dot(p0, cross(p1, p2))

    for k in 0 ..< 3:
      let ke = edgeKey(tv[k], tv[(k + 1) mod 3])
      var found = false
      for i in 0 ..< nUnique:
        if edgeKeys[i] == ke:
          found = true
          break
      if not found and nUnique < MAX_EDGES:
        edgeKeys[nUnique] = ke
        nUnique += 1

  let euler = m.activeVerts - nUnique + m.activeTris
  (m.activeTris > 0 and area > 0.0, euler, area, vol6 / 6.0)

proc hashSurvivingMesh(hIn: uint64, m: var QemMesh): uint64 =
  var h = hIn
  h = fnv1a64(h, uint64(m.activeVerts))
  h = fnv1a64(h, uint64(m.activeTris))
  h = fnv1a64(h, uint64(m.collapsesDone))
  h = fnv1a64(h, quantizeF64(m.totalCollapseError, 1.0e5))
  for vid in 0 ..< m.numVerts:
    if m.verts[vid].alive:
      let p = m.verts[vid].pos
      h = fnv1a64(h, quantizeF64(p.x, 1024.0))
      h = fnv1a64(h, quantizeF64(p.y, 1024.0))
      h = fnv1a64(h, quantizeF64(p.z, 1024.0))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Closed Icosphere (1280 tris -> 320 tris), verify Euler = 2 & volume preserved!
  buildIcosphere(gMesh, 2.5, 3)
  let preSphere = verifyMeshTopology(gMesh)
  if not preSphere.ok or preSphere.euler != 2:
    return 0xDEAD0001'u64
  simplifyMesh(gMesh, 320)
  let postSphere = verifyMeshTopology(gMesh)
  if not postSphere.ok or postSphere.euler != 2 or gMesh.activeTris > 324:
    return 0xDEAD0002'u64
  let volRatio = postSphere.vol / preSphere.vol
  if volRatio < 0.85 or volRatio > 1.05:
    return 0xDEAD0003'u64
  h = hashSurvivingMesh(h, gMesh)

  # 2. Closed Genus-1 Torus (1280 tris -> 384 tris), verify Euler = 0!
  buildTorus(gMesh, 2.2, 0.75, 32, 20)
  let preTorus = verifyMeshTopology(gMesh)
  if not preTorus.ok or preTorus.euler != 0:
    return 0xDEAD0004'u64
  simplifyMesh(gMesh, 384)
  let postTorus = verifyMeshTopology(gMesh)
  if not postTorus.ok or postTorus.euler != 0 or gMesh.activeTris > 388:
    return 0xDEAD0005'u64
  h = hashSurvivingMesh(h, gMesh)

  # 3. Open Ridge Terrain (1922 tris -> 384 tris), verify open disk Euler = 1 & area preserved!
  buildRidgeTerrain(gMesh, 32)
  let preTerrain = verifyMeshTopology(gMesh)
  if not preTerrain.ok or preTerrain.euler != 1:
    return 0xDEAD0006'u64
  simplifyMesh(gMesh, 384)
  let postTerrain = verifyMeshTopology(gMesh)
  if not postTerrain.ok or postTerrain.euler != 1 or gMesh.activeTris > 388:
    return 0xDEAD0007'u64
  let areaRatio = postTerrain.area / preTerrain.area
  if areaRatio < 0.85 or areaRatio > 1.10:
    return 0xDEAD0008'u64
  h = hashSurvivingMesh(h, gMesh)

  h
