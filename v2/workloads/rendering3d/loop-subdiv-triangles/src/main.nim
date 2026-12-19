import halfedge, loop_subdiv

var gMeshA: TriMesh
var gMeshB: TriMesh

proc fnv1a64U64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quantU64(x, scale: float32): uint64 {.inline.} =
  var v = x * scale
  if v > 1.0e8'f32: v = 1.0e8'f32
  if v < -1.0e8'f32: v = -1.0e8'f32
  let q = if v >= 0.0'f32: int64(v + 0.5'f32) else: int64(v - 0.5'f32)
  uint64(q)

proc buildIcosahedron(m: ptr TriMesh) =
  let t = 1.618033988749895'f32
  let rawV = [
    [-1.0'f32,  t,  0.0'f32], [ 1.0'f32,  t,  0.0'f32], [-1.0'f32, -t,  0.0'f32], [ 1.0'f32, -t,  0.0'f32],
    [ 0.0'f32, -1.0'f32,  t], [ 0.0'f32,  1.0'f32,  t], [ 0.0'f32, -1.0'f32, -t], [ 0.0'f32,  1.0'f32, -t],
    [ t,  0.0'f32, -1.0'f32], [ t,  0.0'f32,  1.0'f32], [-t,  0.0'f32, -1.0'f32], [-t,  0.0'f32,  1.0'f32]
  ]
  let rawF = [
    [0'i32, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
    [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
    [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
    [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]
  ]
  m.numVerts = 12
  for i in 0 ..< 12:
    m.verts[i] = v4(rawV[i][0], rawV[i][1], rawV[i][2])
  m.numTris = 20
  for i in 0 ..< 20:
    m.tris[i] = rawF[i]

proc buildOpenStarDome(m: ptr TriMesh) =
  # Open-boundary star canopy with central valence-8 apex + valence-4 ring + boundary corners
  m.numVerts = 17
  m.verts[0] = v4(0.0'f32, 2.2'f32, 0.0'f32) # valence-8 extraordinary center
  for k in 0 ..< 8:
    let a = float32(k) * (6.2831853'f32 / 8.0'f32)
    # Approximate cos/sin deterministically via polynomial table or simple coords
    let r = if (k and 1) == 0: 1.5'f32 else: 1.25'f32
    let h = if (k and 1) == 0: 1.1'f32 else: 1.35'f32
    # Use exact octagonal unit coords
    const cTab = [1.0'f32, 0.70710678'f32, 0.0'f32, -0.70710678'f32, -1.0'f32, -0.70710678'f32, 0.0'f32, 0.70710678'f32]
    const sTab = [0.0'f32, 0.70710678'f32, 1.0'f32,  0.70710678'f32,  0.0'f32, -0.70710678'f32, -1.0'f32, -0.70710678'f32]
    let _ = a
    m.verts[1 + k] = v4(r * cTab[k], h, r * sTab[k])
    m.verts[9 + k] = v4(2.8'f32 * cTab[k], 0.0'f32, 2.8'f32 * sTab[k])

  m.numTris = 0
  for k in 0 ..< 8:
    let nk = (k + 1) and 7
    let i0 = int32(1 + k)
    let i1 = int32(1 + nk)
    let o0 = int32(9 + k)
    let o1 = int32(9 + nk)
    # CCW when viewed from +Y
    m.tris[m.numTris] = [0'i32, i1, i0]
    inc m.numTris
    m.tris[m.numTris] = [i0, i1, o1]
    inc m.numTris
    m.tris[m.numTris] = [i0, o1, o0]
    inc m.numTris

proc benchmark*(): uint64 {.exportc, cdecl.} =
  var h = 14695981039346656037'u64

  # Mesh 1: Closed Icosahedron -> 3 Loop subdivision levels (20 -> 80 -> 320 -> 1280 tris)
  buildIcosahedron(addr gMeshA)
  subdivideLoop(addr gMeshA, addr gMeshB)
  subdivideLoop(addr gMeshB, addr gMeshA)
  subdivideLoop(addr gMeshA, addr gMeshB)
  computeLimitSurface(addr gMeshB)

  # Euler invariant V - E + F == 2 for closed manifold
  if gMeshB.numVerts - gMeshB.numEdges + gMeshB.numTris != 2:
    return 0xDEAD0040'u64

  # Check outward limit normal orientation on icosahedron sphere
  for v in 0 ..< int(gMeshB.numVerts):
    let p = gMeshB.limitPos[v]
    let n = gMeshB.limitNorm[v]
    if p.x * n.x + p.y * n.y + p.z * n.z <= 0.1'f32:
      return 0xDEAD0041'u64

  h = fnv1a64U64(h, uint64(gMeshB.numVerts))
  h = fnv1a64U64(h, uint64(gMeshB.numTris))
  for v in 0 ..< int(gMeshB.numVerts):
    if (v and 3) == 0:
      let p = gMeshB.limitPos[v]
      let n = gMeshB.limitNorm[v]
      h = fnv1a64U64(h, quantU64(p.x, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(p.y, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(p.z, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(n.x, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(n.y, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(n.z, 10000.0'f32))

  # Mesh 2: Open-boundary valence-8 star dome -> 3 Loop subdivision levels (24 -> 96 -> 384 -> 1536 tris)
  buildOpenStarDome(addr gMeshA)
  subdivideLoop(addr gMeshA, addr gMeshB)
  subdivideLoop(addr gMeshB, addr gMeshA)
  subdivideLoop(addr gMeshA, addr gMeshB)
  computeLimitSurface(addr gMeshB)

  var bndCount = 0'u64
  for v in 0 ..< int(gMeshB.numVerts):
    if gMeshB.isBoundary[v]:
      inc bndCount
    if (v and 3) == 0:
      let p = gMeshB.limitPos[v]
      let n = gMeshB.limitNorm[v]
      h = fnv1a64U64(h, quantU64(p.x, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(p.y, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(p.z, 10000.0'f32))
      h = fnv1a64U64(h, quantU64(n.y, 10000.0'f32))

  if bndCount == 0:
    return 0xDEAD0042'u64

  h = fnv1a64U64(h, bndCount)
  h
