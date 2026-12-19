const
  MAX_VERTS* = 2048
  MAX_TRIS* = 4096
  MAX_EDGES* = 6144
  MAX_CORNERS* = MAX_TRIS * 3

type
  Vec4* {.importc: "Vec4f", header: "simd_vec.h", bycopy.} = object
    x*, y*, z*, w*: float32

  EdgeRec* = object
    v0*, v1*: int32
    t0*, c0*: int32
    t1*, c1*: int32
    opp0*, opp1*: int32
    midVert*: int32

  TriMesh* = object
    numVerts*: int32
    numTris*: int32
    numEdges*: int32
    verts*: array[MAX_VERTS, Vec4]
    tris*: array[MAX_TRIS, array[3, int32]]
    oppCorner*: array[MAX_CORNERS, int32]
    cornerEdge*: array[MAX_CORNERS, int32]
    edges*: array[MAX_EDGES, EdgeRec]
    # Per-vertex CCW 1-ring adjacency
    ringStart*: array[MAX_VERTS, int32]
    ringLen*: array[MAX_VERTS, int32]
    isBoundary*: array[MAX_VERTS, bool]
    ringVerts*: array[MAX_CORNERS * 2, int32]
    # Limit surface output
    limitPos*: array[MAX_VERTS, Vec4]
    limitNorm*: array[MAX_VERTS, Vec4]

proc v4*(x, y, z: float32): Vec4 {.inline.} =
  Vec4(x: x, y: y, z: z, w: 0.0f)

proc addV*(a, b: Vec4): Vec4 {.inline.} =
  Vec4(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z, w: 0.0f)

proc scaleV*(a: Vec4, s: float32): Vec4 {.inline.} =
  Vec4(x: a.x * s, y: a.y * s, z: a.z * s, w: 0.0f)

# Edge hash table for O(E) half-edge & opposite corner construction
const HASH_CAP = 16384
type
  HashSlot = object
    key: uint64
    edgeIdx: int32

var gEdgeHash: array[HASH_CAP, HashSlot]
var gVertCornerHead: array[MAX_VERTS, int32]
var gCornerNext: array[MAX_CORNERS, int32]

proc edgeKey(a, b: int32): uint64 {.inline.} =
  let lo = if a < b: uint64(a) else: uint64(b)
  let hi = if a < b: uint64(b) else: uint64(a)
  (lo shl 32) or hi or 0x8000000000000000'u64

proc buildAdjacency*(m: ptr TriMesh) =
  for i in 0 ..< HASH_CAP:
    gEdgeHash[i].key = 0'u64
    gEdgeHash[i].edgeIdx = -1

  for i in 0 ..< int(m.numTris) * 3:
    m.oppCorner[i] = -1
    m.cornerEdge[i] = -1

  for v in 0 ..< int(m.numVerts):
    gVertCornerHead[v] = -1

  m.numEdges = 0
  for t in 0 ..< int(m.numTris):
    for k in 0 ..< 3:
      let c = t * 3 + k
      let va = m.tris[t][k]
      let vb = m.tris[t][(k + 1) mod 3]
      let vOpp = m.tris[t][(k + 2) mod 3]

      gCornerNext[c] = gVertCornerHead[va]
      gVertCornerHead[va] = int32(c)

      let key = edgeKey(va, vb)
      var slot = int((key * 11400714819323198485'u64) shr 50) and (HASH_CAP - 1)
      while gEdgeHash[slot].key != 0'u64 and gEdgeHash[slot].key != key:
        slot = (slot + 1) and (HASH_CAP - 1)

      if gEdgeHash[slot].key == 0'u64:
        let ei = m.numEdges
        inc m.numEdges
        gEdgeHash[slot].key = key
        gEdgeHash[slot].edgeIdx = ei
        m.edges[ei] = EdgeRec(
          v0: va, v1: vb,
          t0: int32(t), c0: int32(c),
          t1: -1, c1: -1,
          opp0: vOpp, opp1: -1,
          midVert: -1
        )
        m.cornerEdge[c] = ei
      else:
        let ei = gEdgeHash[slot].edgeIdx
        m.edges[ei].t1 = int32(t)
        m.edges[ei].c1 = int32(c)
        m.edges[ei].opp1 = vOpp
        m.cornerEdge[c] = ei
        let oc = m.edges[ei].c0
        m.oppCorner[c] = oc
        m.oppCorner[oc] = int32(c)

  # Build ordered CCW 1-ring neighbor list around every vertex
  var ringCursor: int32 = 0
  for v in 0 ..< int(m.numVerts):
    m.ringStart[v] = ringCursor
    let firstC = gVertCornerHead[v]
    if firstC < 0:
      m.ringLen[v] = 0
      m.isBoundary[v] = true
      continue

    # Walk clockwise backwards via prev-corner opposite to find boundary start if any
    var startC = firstC
    var isBnd = false
    var steps = 0
    while steps < 64:
      inc steps
      let t = int(startC div 3)
      let k = int(startC mod 3)
      let prevC = t * 3 + ((k + 2) mod 3)
      let opp = m.oppCorner[prevC]
      if opp < 0:
        isBnd = true
        break
      # opp is in adjacent triangle along edge (v, prev_vert), starting at v?
      # In CCW triangle (a, b, c), prevC is edge (c -> a=v). Its opposite half-edge goes (a=v -> c)!
      startC = opp
      if startC == firstC:
        break

    m.isBoundary[v] = isBnd
    var curC = startC
    var count: int32 = 0
    steps = 0
    while steps < 64:
      inc steps
      let t = int(curC div 3)
      let k = int(curC mod 3)
      let nextV = m.tris[t][(k + 1) mod 3]
      m.ringVerts[ringCursor] = nextV
      inc ringCursor
      inc count

      let opp = m.oppCorner[curC]
      if opp < 0:
        # Reached right boundary edge: append the final closing boundary vertex
        let lastV = m.tris[t][(k + 2) mod 3]
        m.ringVerts[ringCursor] = lastV
        inc ringCursor
        inc count
        break

      # opp is edge (nextV -> v); next outgoing corner from v in that triangle is (opp_k + 1) % 3
      let ot = int(opp div 3)
      let ok = int(opp mod 3)
      curC = ot * 3 + ((ok + 1) mod 3)
      if curC == startC:
        break

    m.ringLen[v] = count
