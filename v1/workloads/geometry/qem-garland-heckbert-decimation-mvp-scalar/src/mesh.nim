{.push checks: off.}

import vec3, quadric

const
  MAX_VERTS* = 2048
  MAX_TRIS* = 4096
  MAX_EDGES* = 6144
  MAX_VLINKS* = 24576
  EDGE_HT_SIZE* = 16384 # power of 2

type
  Vertex* = object
    pos*: Vec3
    q*: Quadric
    triHead*: int32
    alive*: bool
    isBorder*: bool

  Triangle* = object
    v*: array[3, int32]
    normal*: Vec3
    area*: float64
    alive*: bool

  EdgeEntry* = object
    v0*, v1*: int32
    optPos*: Vec3
    cost*: float64
    heapIdx*: int32
    alive*: bool

  VertTriLink* = object
    triIdx*: int32
    next*: int32

  EdgeHashSlot* = object
    key*: uint64
    edgeId*: int32

  QemMesh* = object
    verts*: array[MAX_VERTS, Vertex]
    tris*: array[MAX_TRIS, Triangle]
    edges*: array[MAX_EDGES, EdgeEntry]
    links*: array[MAX_VLINKS, VertTriLink]
    edgeHt*: array[EDGE_HT_SIZE, EdgeHashSlot]
    heap*: array[MAX_EDGES, int32]
    numVerts*: int32
    numTris*: int32
    numEdges*: int32
    numLinks*: int32
    freeLinkHead*: int32
    heapSize*: int32
    activeVerts*: int32
    activeTris*: int32
    totalCollapseError*: float64
    collapsesDone*: int32

var gMesh*: QemMesh

proc edgeKey*(a, b: int32): uint64 {.inline.} =
  let lo = if a < b: a else: b
  let hi = if a < b: b else: a
  (uint64(lo + 1) shl 32) or uint64(hi + 1)

proc resetMesh*(m: var QemMesh) =
  m.numVerts = 0
  m.numTris = 0
  m.numEdges = 0
  m.numLinks = 0
  m.freeLinkHead = -1
  m.heapSize = 0
  m.activeVerts = 0
  m.activeTris = 0
  m.totalCollapseError = 0.0
  m.collapsesDone = 0
  for i in 0 ..< EDGE_HT_SIZE:
    m.edgeHt[i].key = 0'u64
    m.edgeHt[i].edgeId = -1

proc addVertex*(m: var QemMesh, p: Vec3): int32 =
  let id = m.numVerts
  m.numVerts += 1
  m.activeVerts += 1
  m.verts[id].pos = p
  m.verts[id].q = zeroQuadric()
  m.verts[id].triHead = -1
  m.verts[id].alive = true
  m.verts[id].isBorder = false
  id

proc allocLink(m: var QemMesh): int32 {.inline.} =
  if m.freeLinkHead >= 0:
    let idx = m.freeLinkHead
    m.freeLinkHead = m.links[idx].next
    return idx
  let idx = m.numLinks
  m.numLinks += 1
  idx

proc freeLink(m: var QemMesh, idx: int32) {.inline.} =
  m.links[idx].next = m.freeLinkHead
  m.freeLinkHead = idx

proc linkVertTri*(m: var QemMesh, vid, tid: int32) =
  let lid = m.allocLink()
  m.links[lid].triIdx = tid
  m.links[lid].next = m.verts[vid].triHead
  m.verts[vid].triHead = lid

proc unlinkVertTri*(m: var QemMesh, vid, tid: int32) =
  var prev: int32 = -1
  var cur = m.verts[vid].triHead
  while cur >= 0:
    if m.links[cur].triIdx == tid:
      let nxt = m.links[cur].next
      if prev < 0:
        m.verts[vid].triHead = nxt
      else:
        m.links[prev].next = nxt
      m.freeLink(cur)
      return
    prev = cur
    cur = m.links[cur].next

proc updateTriGeom*(m: var QemMesh, tid: int32) =
  let p0 = m.verts[m.tris[tid].v[0]].pos
  let p1 = m.verts[m.tris[tid].v[1]].pos
  let p2 = m.verts[m.tris[tid].v[2]].pos
  let c = cross(p1 - p0, p2 - p0)
  let l = length(c)
  m.tris[tid].area = 0.5 * l
  if l > 1.0e-12:
    m.tris[tid].normal = c * (1.0 / l)
  else:
    m.tris[tid].normal = v3(0.0, 0.0, 1.0)

proc addTriangle*(m: var QemMesh, a, b, c: int32): int32 =
  let id = m.numTris
  m.numTris += 1
  m.activeTris += 1
  m.tris[id].v = [a, b, c]
  m.tris[id].alive = true
  m.updateTriGeom(id)
  m.linkVertTri(a, id)
  m.linkVertTri(b, id)
  m.linkVertTri(c, id)
  id

proc htLookup*(m: var QemMesh, a, b: int32): int32 =
  let key = edgeKey(a, b)
  var idx = int((key * 0x9E3779B97F4A7C15'u64) shr 50) and (EDGE_HT_SIZE - 1)
  while m.edgeHt[idx].key != 0'u64:
    if m.edgeHt[idx].key == key:
      return m.edgeHt[idx].edgeId
    idx = (idx + 1) and (EDGE_HT_SIZE - 1)
  -1

proc htInsert*(m: var QemMesh, a, b, eid: int32) =
  let key = edgeKey(a, b)
  var idx = int((key * 0x9E3779B97F4A7C15'u64) shr 50) and (EDGE_HT_SIZE - 1)
  while m.edgeHt[idx].key != 0'u64:
    if m.edgeHt[idx].key == key:
      m.edgeHt[idx].edgeId = eid
      return
    idx = (idx + 1) and (EDGE_HT_SIZE - 1)
  m.edgeHt[idx].key = key
  m.edgeHt[idx].edgeId = eid

proc htRemove*(m: var QemMesh, a, b: int32) =
  let key = edgeKey(a, b)
  var idx = int((key * 0x9E3779B97F4A7C15'u64) shr 50) and (EDGE_HT_SIZE - 1)
  while m.edgeHt[idx].key != 0'u64:
    if m.edgeHt[idx].key == key:
      m.edgeHt[idx].edgeId = -1
      return
    idx = (idx + 1) and (EDGE_HT_SIZE - 1)
