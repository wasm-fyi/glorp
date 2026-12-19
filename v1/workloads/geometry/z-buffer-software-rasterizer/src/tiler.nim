{.push checks: off.}

import math3d

const
  ScreenW* = 256'i32
  ScreenH* = 192'i32
  TileSize* = 8'i32
  TilesX* = ScreenW div TileSize # 32
  TilesY* = ScreenH div TileSize # 24
  NumTiles* = TilesX * TilesY    # 768
  MaxScreenTris* = 4096
  MaxTileRefs* = 32768

type
  ClipVertex* = object
    clip*: Vec4f
    normal*: Vec3f
    u*, v*: float32
    r*, g*, b*: float32

  ScreenVertex* = object
    sx*, sy*: int32     # 28.4 fixed-point screen coordinates
    zNdc*: float32      # [0, 1] depth
    invW*: float32      # 1 / w
    uOverW*, vOverW*: float32
    rOverW*, gOverW*, bOverW*: float32
    nxOverW*, nyOverW*, nzOverW*: float32

  ScreenTri* = object
    v0*, v1*, v2*: ScreenVertex
    a0*, b0*, c0*, bias0*: int64
    a1*, b1*, c1*, bias1*: int64
    a2*, b2*, c2*, bias2*: int64
    invArea*: float32
    minX*, minY*, maxX*, maxY*: int32

  TileNode* = object
    triIdx*: int32
    next*: int32

  TileBinner* = object
    tris*: array[MaxScreenTris, ScreenTri]
    numTris*: int32
    tileHead*: array[NumTiles, int32]
    nodes*: array[MaxTileRefs, TileNode]
    numNodes*: int32

proc resetTiles*(tb: var TileBinner) =
  tb.numTris = 0
  tb.numNodes = 0
  for i in 0 ..< NumTiles:
    tb.tileHead[i] = -1'i32

proc isTopLeft*(dx, dy: int32): bool {.inline.} =
  (dy < 0) or (dy == 0 and dx > 0)

proc setupEdge*(x0, y0, x1, y1: int32; a, b, c, bias: var int64) {.inline.} =
  # Edge function E(x, y) = (y0 - y1)*x + (x1 - x0)*y + (x0*y1 - y0*x1)
  # Wait: standard CCW top-left rule in screen space (Y down):
  # For CCW in Y-down, area2 = (x1 - x0)*(y2 - y0) - (y1 - y0)*(x2 - x0) > 0
  # Edge (0->1) evaluated at p: (x1 - x0)*(py - y0) - (y1 - y0)*(px - x0)
  # = -(y1 - y0)*px + (x1 - x0)*py + (y1 - y0)*x0 - (x1 - x0)*y0
  let dx = x1 - x0
  let dy = y1 - y0
  a = int64(-dy)
  b = int64(dx)
  c = int64(dy) * int64(x0) - int64(dx) * int64(y0)
  bias = if isTopLeft(dx, dy): 0'i64 else: -1'i64

proc evalEdge*(a, b, c: int64; px, py: int32): int64 {.inline.} =
  a * int64(px) + b * int64(py) + c

proc lerpClipVertex(a, b: ClipVertex, t: float32): ClipVertex {.inline.} =
  ClipVertex(
    clip: Vec4f(
      x: a.clip.x + (b.clip.x - a.clip.x) * t,
      y: a.clip.y + (b.clip.y - a.clip.y) * t,
      z: a.clip.z + (b.clip.z - a.clip.z) * t,
      w: a.clip.w + (b.clip.w - a.clip.w) * t
    ),
    normal: a.normal + (b.normal - a.normal) * t,
    u: a.u + (b.u - a.u) * t,
    v: a.v + (b.v - a.v) * t,
    r: a.r + (b.r - a.r) * t,
    g: a.g + (b.g - a.g) * t,
    b: a.b + (b.b - a.b) * t
  )

proc clipNearPlane*(inVerts: array[3, ClipVertex]; outVerts: var array[4, ClipVertex]): int32 =
  # Clip against z + w >= 0 (near plane)
  var cnt = 0'i32
  var prev = inVerts[2]
  var dPrev = prev.clip.z + prev.clip.w
  var inPrev = dPrev >= 0.0'f32

  for i in 0 ..< 3:
    let curr = inVerts[i]
    let dCurr = curr.clip.z + curr.clip.w
    let inCurr = dCurr >= 0.0'f32
    if inCurr != inPrev:
      let denom = dPrev - dCurr
      let t = if denom != 0.0'f32: dPrev / denom else: 0.5'f32
      outVerts[cnt] = lerpClipVertex(prev, curr, t)
      inc cnt
    if inCurr:
      outVerts[cnt] = curr
      inc cnt
    prev = curr
    dPrev = dCurr
    inPrev = inCurr
  cnt

proc projectVertex*(cv: ClipVertex): ScreenVertex {.inline.} =
  let invW = if cv.clip.w > 1e-6'f32: 1.0'f32 / cv.clip.w else: 1.0'f32
  let ndcX = cv.clip.x * invW
  let ndcY = cv.clip.y * invW
  let ndcZ = cv.clip.z * invW
  let fx = (ndcX + 1.0'f32) * 0.5'f32 * float32(ScreenW)
  let fy = (1.0'f32 - ndcY) * 0.5'f32 * float32(ScreenH)
  let sx = int32(fx * 16.0'f32 + (if fx >= 0.0'f32: 0.5'f32 else: -0.5'f32))
  let sy = int32(fy * 16.0'f32 + (if fy >= 0.0'f32: 0.5'f32 else: -0.5'f32))
  let z01 = (ndcZ + 1.0'f32) * 0.5'f32
  ScreenVertex(
    sx: sx,
    sy: sy,
    zNdc: if z01 < 0.0'f32: 0.0'f32 elif z01 > 1.0'f32: 1.0'f32 else: z01,
    invW: invW,
    uOverW: cv.u * invW,
    vOverW: cv.v * invW,
    rOverW: cv.r * invW,
    gOverW: cv.g * invW,
    bOverW: cv.b * invW,
    nxOverW: cv.normal.x * invW,
    nyOverW: cv.normal.y * invW,
    nzOverW: cv.normal.z * invW
  )

proc submitScreenTriangle*(tb: var TileBinner; sv0, sv1, sv2: ScreenVertex) =
  if tb.numTris >= MaxScreenTris:
    return

  # Compute signed 2x area in 28.4 fixed-point
  let dx1 = int64(sv1.sx - sv0.sx)
  let dy1 = int64(sv1.sy - sv0.sy)
  let dx2 = int64(sv2.sx - sv0.sx)
  let dy2 = int64(sv2.sy - sv0.sy)
  var area2 = dx1 * dy2 - dy1 * dx2

  var a = sv0
  var b = sv1
  var c = sv2
  if area2 >= 0'i64:
    # Backface cull (Y-up CCW maps to negative area2 in Y-down screen space)
    return
  # Convert Y-up CCW (area2 < 0) to positive Y-down edge-function orientation
  swap(b, c)
  area2 = -area2

  var minPx = min(a.sx, min(b.sx, c.sx)) shr 4
  var maxPx = (max(a.sx, max(b.sx, c.sx)) + 15) shr 4
  var minPy = min(a.sy, min(b.sy, c.sy)) shr 4
  var maxPy = (max(a.sy, max(b.sy, c.sy)) + 15) shr 4

  if maxPx < 0 or minPx >= ScreenW or maxPy < 0 or minPy >= ScreenH:
    return

  if minPx < 0: minPx = 0
  if minPy < 0: minPy = 0
  if maxPx >= ScreenW: maxPx = ScreenW - 1
  if maxPy >= ScreenH: maxPy = ScreenH - 1

  let triIdx = tb.numTris
  inc tb.numTris

  var st = addr tb.tris[triIdx]
  st.v0 = a
  st.v1 = b
  st.v2 = c
  setupEdge(a.sx, a.sy, b.sx, b.sy, st.a0, st.b0, st.c0, st.bias0)
  setupEdge(b.sx, b.sy, c.sx, c.sy, st.a1, st.b1, st.c1, st.bias1)
  setupEdge(c.sx, c.sy, a.sx, a.sy, st.a2, st.b2, st.c2, st.bias2)
  st.invArea = 1.0'f32 / float32(area2)
  st.minX = minPx
  st.minY = minPy
  st.maxX = maxPx
  st.maxY = maxPy

  let tx0 = minPx div TileSize
  let tx1 = maxPx div TileSize
  let ty0 = minPy div TileSize
  let ty1 = maxPy div TileSize

  # Bin triangle into overlapping 8x8 tiles with trivial-reject edge corner test
  for ty in ty0 .. ty1:
    let py0 = (ty * TileSize) shl 4
    let py1 = ((ty + 1) * TileSize) shl 4
    for tx in tx0 .. tx1:
      let px0 = (tx * TileSize) shl 4
      let px1 = ((tx + 1) * TileSize) shl 4

      # Trivial reject: if all 4 corners of tile are strictly outside any edge, skip tile
      let r0x = if st.a0 >= 0: px1 else: px0
      let r0y = if st.b0 >= 0: py1 else: py0
      if evalEdge(st.a0, st.b0, st.c0, r0x, r0y) + st.bias0 < 0: continue

      let r1x = if st.a1 >= 0: px1 else: px0
      let r1y = if st.b1 >= 0: py1 else: py0
      if evalEdge(st.a1, st.b1, st.c1, r1x, r1y) + st.bias1 < 0: continue

      let r2x = if st.a2 >= 0: px1 else: px0
      let r2y = if st.b2 >= 0: py1 else: py0
      if evalEdge(st.a2, st.b2, st.c2, r2x, r2y) + st.bias2 < 0: continue

      if tb.numNodes >= MaxTileRefs:
        return
      let tileId = ty * TilesX + tx
      let nodeIdx = tb.numNodes
      inc tb.numNodes
      tb.nodes[nodeIdx] = TileNode(triIdx: triIdx, next: tb.tileHead[tileId])
      tb.tileHead[tileId] = nodeIdx
