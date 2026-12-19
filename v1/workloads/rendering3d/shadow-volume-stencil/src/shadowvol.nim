import std/math

const
  FbW* = 96
  FbH* = 72
  MaxVerts* = 256
  MaxTris* = 256
  MaxEdges* = 512
  MaxVolTris* = 1024
  ExtrudeDist* = 22.0'f32

type
  Vec3* = object
    x*, y*, z*: float32

  Vec4* = object
    x*, y*, z*, w*: float32

  Mat4* = array[16, float32]

  Tri* = object
    v0*, v1*, v2*: int32
    normal*: Vec3
    center*: Vec3
    color*: Vec3
    isOccluder*: bool

  WingedEdge* = object
    v0*, v1*: int32
    triA*, triB*: int32

  VolTri* = object
    a*, b*, c*: Vec3

  RenderStats* = object
    silhouetteEdges*: uint32
    volumeTris*: uint32
    zFailIncs*: uint32
    zFailDecs*: uint32
    shadowedPixels*: uint32
    litPixels*: uint32

  ShadowScene* = object
    verts*: array[MaxVerts, Vec3]
    numVerts*: int32
    tris*: array[MaxTris, Tri]
    numTris*: int32
    edges*: array[MaxEdges, WingedEdge]
    numEdges*: int32
    volTris*: array[MaxVolTris, VolTri]
    numVolTris*: int32
    isLit*: array[MaxTris, bool]
    zbuf*: array[FbW * FbH, float32]
    stencil*: array[FbW * FbH, int8]
    rgba*: array[FbW * FbH * 4, uint8]
    stats*: RenderStats

proc v3*(x, y, z: float32): Vec3 {.inline.} = Vec3(x: x, y: y, z: z)
proc `+`*(a, b: Vec3): Vec3 {.inline.} = v3(a.x + b.x, a.y + b.y, a.z + b.z)
proc `-`*(a, b: Vec3): Vec3 {.inline.} = v3(a.x - b.x, a.y - b.y, a.z - b.z)
proc `*`*(a: Vec3, s: float32): Vec3 {.inline.} = v3(a.x * s, a.y * s, a.z * s)
proc dot*(a, b: Vec3): float32 {.inline.} = a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  v3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)

proc norm*(a: Vec3): Vec3 {.inline.} =
  let l = sqrt(dot(a, a))
  if l < 1e-7'f32: return v3(0, 1, 0)
  a * (1.0'f32 / l)

proc clampf*(v, lo, hi: float32): float32 {.inline.} =
  if v < lo: lo elif v > hi: hi else: v

proc mat4Mul*(a, b: Mat4): Mat4 =
  for c in 0 ..< 4:
    for r in 0 ..< 4:
      result[c * 4 + r] =
        a[0 * 4 + r] * b[c * 4 + 0] +
        a[1 * 4 + r] * b[c * 4 + 1] +
        a[2 * 4 + r] * b[c * 4 + 2] +
        a[3 * 4 + r] * b[c * 4 + 3]

proc mat4MulVec4*(m: Mat4, v: Vec4): Vec4 {.inline.} =
  Vec4(
    x: m[0] * v.x + m[4] * v.y + m[8] * v.z + m[12] * v.w,
    y: m[1] * v.x + m[5] * v.y + m[9] * v.z + m[13] * v.w,
    z: m[2] * v.x + m[6] * v.y + m[10] * v.z + m[14] * v.w,
    w: m[3] * v.x + m[7] * v.y + m[11] * v.z + m[15] * v.w,
  )

proc mat4LookAt*(eye, target, up: Vec3): Mat4 =
  let f = norm(target - eye)
  let s = norm(cross(f, up))
  let u = cross(s, f)
  result = [
    s.x, u.x, -f.x, 0,
    s.y, u.y, -f.y, 0,
    s.z, u.z, -f.z, 0,
    -dot(s, eye), -dot(u, eye), dot(f, eye), 1
  ]

proc mat4Perspective*(fovYRad, aspect, near, far: float32): Mat4 =
  let f = 1.0'f32 / float32(tan(float64(fovYRad) * 0.5))
  let fn = 1.0'f32 / (near - far)
  result = [
    f / aspect, 0, 0, 0,
    0, f, 0, 0,
    0, 0, (far + near) * fn, -1,
    0, 0, 2.0'f32 * far * near * fn, 0
  ]

proc addVert(s: var ShadowScene, p: Vec3): int32 =
  let idx = s.numVerts
  s.verts[idx] = p
  inc s.numVerts
  idx

proc addTriIdx(s: var ShadowScene, i0, i1, i2: int32, col: Vec3, occ: bool) =
  let a = s.verts[i0]
  let b = s.verts[i1]
  let c = s.verts[i2]
  let n = norm(cross(b - a, c - a))
  let cen = (a + b + c) * (1.0'f32 / 3.0'f32)
  s.tris[s.numTris] = Tri(v0: i0, v1: i1, v2: i2, normal: n, center: cen, color: col, isOccluder: occ)
  inc s.numTris

proc addClosedBox*(s: var ShadowScene, center, half: Vec3, yaw: float32, col: Vec3, occ: bool) =
  let cy = cos(yaw)
  let sy = sin(yaw)
  let offsets = [
    v3(-half.x, -half.y, -half.z),
    v3( half.x, -half.y, -half.z),
    v3( half.x,  half.y, -half.z),
    v3(-half.x,  half.y, -half.z),
    v3(-half.x, -half.y,  half.z),
    v3( half.x, -half.y,  half.z),
    v3( half.x,  half.y,  half.z),
    v3(-half.x,  half.y,  half.z),
  ]
  var v: array[8, int32]
  for i in 0 ..< 8:
    let p = offsets[i]
    let rp = v3(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z)
    v[i] = s.addVert(center + rp)

  # Outward CCW faces
  let quads = [
    [0, 3, 2, 1],
    [5, 6, 7, 4],
    [4, 7, 3, 0],
    [1, 2, 6, 5],
    [3, 7, 6, 2],
    [4, 0, 1, 5],
  ]
  for q in quads:
    s.addTriIdx(v[q[0]], v[q[1]], v[q[2]], col, occ)
    s.addTriIdx(v[q[0]], v[q[2]], v[q[3]], col, occ)

proc addClosedOctahedron*(s: var ShadowScene, center: Vec3, r, yaw: float32, col: Vec3, occ: bool) =
  let cy = cos(yaw)
  let sy = sin(yaw)
  let top = s.addVert(center + v3(0, r, 0))
  let bot = s.addVert(center + v3(0, -r, 0))
  let raw = [v3(r, 0, 0), v3(0, 0, -r), v3(-r, 0, 0), v3(0, 0, r)]
  var ring: array[4, int32]
  for i in 0 ..< 4:
    let p = raw[i]
    ring[i] = s.addVert(center + v3(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z))
  for i in 0 ..< 4:
    let j = (i + 1) and 3
    s.addTriIdx(ring[i], top, ring[j], col, occ)
    s.addTriIdx(ring[j], bot, ring[i], col, occ)

proc addEdge(s: var ShadowScene, a, b, triIdx: int32) =
  # Look for reverse half-edge (b, a) already registered
  for ei in 0 ..< s.numEdges:
    if s.edges[ei].v0 == b and s.edges[ei].v1 == a and s.edges[ei].triB < 0:
      s.edges[ei].triB = triIdx
      return
  s.edges[s.numEdges] = WingedEdge(v0: a, v1: b, triA: triIdx, triB: -1)
  inc s.numEdges

proc buildWingedEdges*(s: var ShadowScene) =
  s.numEdges = 0
  for ti in 0 ..< s.numTris:
    if not s.tris[ti].isOccluder:
      continue
    let t = s.tris[ti]
    s.addEdge(t.v0, t.v1, ti)
    s.addEdge(t.v1, t.v2, ti)
    s.addEdge(t.v2, t.v0, ti)

proc buildScene*(s: var ShadowScene) =
  s.numVerts = 0
  s.numTris = 0
  s.numEdges = 0

  # Receiver floor slab (non-occluder) + wall backdrop
  s.addClosedBox(v3(0.0, -1.25, 0.5), v3(5.2, 0.25, 5.2), 0.0, v3(0.66, 0.64, 0.60), false)
  s.addClosedBox(v3(0.0, 0.8, 4.5), v3(5.2, 2.1, 0.25), 0.0, v3(0.46, 0.52, 0.60), false)

  # Closed 2-manifold shadow-casting occluders
  s.addClosedBox(v3(-1.35, -0.05, 0.1), v3(0.48, 0.95, 0.48), 0.35, v3(0.84, 0.42, 0.22), true)
  s.addClosedBox(v3(1.25, -0.25, 0.4), v3(0.55, 0.75, 0.45), -0.45, v3(0.28, 0.58, 0.78), true)
  s.addClosedOctahedron(v3(0.05, 0.45, -0.35), 0.62, 0.55, v3(0.92, 0.76, 0.24), true)
  s.addClosedBox(v3(-0.15, -0.72, 1.55), v3(0.95, 0.28, 0.42), 0.15, v3(0.42, 0.74, 0.48), true)

  s.buildWingedEdges()

proc pushVolTri(s: var ShadowScene, a, b, c: Vec3) =
  if s.numVolTris < MaxVolTris:
    s.volTris[s.numVolTris] = VolTri(a: a, b: b, c: c)
    inc s.numVolTris

proc extrudePos(p, lightPos: Vec3): Vec3 {.inline.} =
  p + norm(p - lightPos) * ExtrudeDist

# Extract silhouette edges from winged-edge graph and build closed watertight shadow volume
proc buildShadowVolume*(s: var ShadowScene, lightPos: Vec3) =
  s.numVolTris = 0
  s.stats.silhouetteEdges = 0

  for ti in 0 ..< s.numTris:
    if not s.tris[ti].isOccluder:
      s.isLit[ti] = false
      continue
    let toL = lightPos - s.tris[ti].center
    s.isLit[ti] = dot(s.tris[ti].normal, toL) > 0.0'f32

  # Extrude silhouette edges where one incident face is lit and the other is dark
  for ei in 0 ..< s.numEdges:
    let e = s.edges[ei]
    if e.triB < 0:
      continue
    let litA = s.isLit[e.triA]
    let litB = s.isLit[e.triB]
    if litA == litB:
      continue

    inc s.stats.silhouetteEdges
    var aIdx = e.v0
    var bIdx = e.v1
    # Orient so edge follows lit face winding; extrude outward CW/CCW consistently
    if not litA:
      swap(aIdx, bIdx)

    let a = s.verts[aIdx]
    let b = s.verts[bIdx]
    let aInf = extrudePos(a, lightPos)
    let bInf = extrudePos(b, lightPos)

    # Outward-facing side quad (CCW when viewed from outside shadow volume)
    s.pushVolTri(a, bInf, b)
    s.pushVolTri(a, aInf, bInf)

  # Caps for watertight Carmack's Reverse z-fail volume
  for ti in 0 ..< s.numTris:
    let t = s.tris[ti]
    if not t.isOccluder:
      continue
    let v0 = s.verts[t.v0]
    let v1 = s.verts[t.v1]
    let v2 = s.verts[t.v2]
    if s.isLit[ti]:
      # Front cap (outward normal matches lit face)
      s.pushVolTri(v0, v1, v2)
    else:
      # Back cap extruded to infinity (outward normal matches dark face)
      s.pushVolTri(extrudePos(v0, lightPos), extrudePos(v1, lightPos), extrudePos(v2, lightPos))

  s.stats.volumeTris = uint32(s.numVolTris)

proc edgeFn(ax, ay, bx, by, cx, cy: float32): float32 {.inline.} =
  (cx - ax) * (by - ay) - (cy - ay) * (bx - ax)

proc quantByte(v: float32): uint8 {.inline.} =
  let c = clampf(v, 0.0'f32, 1.0'f32)
  uint8(sqrt(c) * 255.0'f32 + 0.5'f32)

proc projectTri(camVP: Mat4, p0, p1, p2: Vec3, sx, sy, sz, iw: var array[3, float32]): bool =
  let pts = [p0, p1, p2]
  let fw = float32(FbW)
  let fh = float32(FbH)
  for k in 0 ..< 3:
    let c = mat4MulVec4(camVP, Vec4(x: pts[k].x, y: pts[k].y, z: pts[k].z, w: 1.0'f32))
    if c.w <= 0.05'f32:
      return false
    let invW = 1.0'f32 / c.w
    iw[k] = invW
    sx[k] = ((c.x * invW) * 0.5'f32 + 0.5'f32) * fw
    sy[k] = (0.5'f32 - (c.y * invW) * 0.5'f32) * fh
    sz[k] = c.z * invW
  true

proc renderCarmackReverse*(s: var ShadowScene, camPos, lightPos: Vec3, camVP: Mat4) =
  s.stats.zFailIncs = 0
  s.stats.zFailDecs = 0
  s.stats.shadowedPixels = 0
  s.stats.litPixels = 0

  # Clear buffers
  for y in 0 ..< FbH:
    let t = float32(y) / float32(FbH - 1)
    let r = quantByte(0.08'f32 + 0.14'f32 * t)
    let g = quantByte(0.11'f32 + 0.18'f32 * t)
    let b = quantByte(0.18'f32 + 0.28'f32 * t)
    for x in 0 ..< FbW:
      let idx = y * FbW + x
      s.zbuf[idx] = 1.0'f32
      s.stencil[idx] = 0'i8
      let p = idx * 4
      s.rgba[p + 0] = r
      s.rgba[p + 1] = g
      s.rgba[p + 2] = b
      s.rgba[p + 3] = 255'u8

  # Pass 1: Depth + Ambient Pre-Pass
  for ti in 0 ..< s.numTris:
    let tri = s.tris[ti]
    var sx, sy, sz, iw: array[3, float32]
    if not projectTri(camVP, s.verts[tri.v0], s.verts[tri.v1], s.verts[tri.v2], sx, sy, sz, iw):
      continue
    let area = edgeFn(sx[0], sy[0], sx[1], sy[1], sx[2], sy[2])
    if area >= -1e-4'f32:
      continue
    let invArea = 1.0'f32 / area

    let minX = max(0, int(floor(min(sx[0], min(sx[1], sx[2])))))
    let maxX = min(FbW - 1, int(ceil(max(sx[0], max(sx[1], sx[2])))))
    let minY = max(0, int(floor(min(sy[0], min(sy[1], sy[2])))))
    let maxY = min(FbH - 1, int(ceil(max(sy[0], max(sy[1], sy[2])))))

    for y in minY .. maxY:
      let py = float32(y) + 0.5'f32
      for x in minX .. maxX:
        let px = float32(x) + 0.5'f32
        let b0 = edgeFn(sx[1], sy[1], sx[2], sy[2], px, py) * invArea
        let b1 = edgeFn(sx[2], sy[2], sx[0], sy[0], px, py) * invArea
        let b2 = edgeFn(sx[0], sy[0], sx[1], sy[1], px, py) * invArea
        if b0 >= 0.0'f32 and b1 >= 0.0'f32 and b2 >= 0.0'f32:
          let depth = b0 * sz[0] + b1 * sz[1] + b2 * sz[2]
          let idx = y * FbW + x
          if depth >= 0.0'f32 and depth < s.zbuf[idx]:
            s.zbuf[idx] = depth
            let p = idx * 4
            s.rgba[p + 0] = quantByte(tri.color.x * 0.22'f32)
            s.rgba[p + 1] = quantByte(tri.color.y * 0.22'f32)
            s.rgba[p + 2] = quantByte(tri.color.z * 0.24'f32)

  # Pass 2: Carmack's Reverse (z-fail) Stencil Pass
  for vi in 0 ..< s.numVolTris:
    let vt = s.volTris[vi]
    var sx, sy, sz, iw: array[3, float32]
    if not projectTri(camVP, vt.a, vt.b, vt.c, sx, sy, sz, iw):
      continue
    let area = edgeFn(sx[0], sy[0], sx[1], sy[1], sx[2], sy[2])
    if abs(area) < 1e-4'f32:
      continue
    let invArea = 1.0'f32 / area
    # In Y-down screen coords, CCW front-facing has area < 0, back-facing has area > 0
    let isBack = area > 0.0'f32

    let minX = max(0, int(floor(min(sx[0], min(sx[1], sx[2])))))
    let maxX = min(FbW - 1, int(ceil(max(sx[0], max(sx[1], sx[2])))))
    let minY = max(0, int(floor(min(sy[0], min(sy[1], sy[2])))))
    let maxY = min(FbH - 1, int(ceil(max(sy[0], max(sy[1], sy[2])))))

    for y in minY .. maxY:
      let py = float32(y) + 0.5'f32
      for x in minX .. maxX:
        let px = float32(x) + 0.5'f32
        let b0 = edgeFn(sx[1], sy[1], sx[2], sy[2], px, py) * invArea
        let b1 = edgeFn(sx[2], sy[2], sx[0], sy[0], px, py) * invArea
        let b2 = edgeFn(sx[0], sy[0], sx[1], sy[1], px, py) * invArea
        if b0 >= 0.0'f32 and b1 >= 0.0'f32 and b2 >= 0.0'f32:
          let depth = b0 * sz[0] + b1 * sz[1] + b2 * sz[2]
          let idx = y * FbW + x
          # z-fail test: depth >= zbuf[idx]
          if depth >= s.zbuf[idx] - 1e-5'f32:
            if isBack:
              s.stencil[idx] = s.stencil[idx] + 1'i8
              inc s.stats.zFailIncs
            else:
              s.stencil[idx] = s.stencil[idx] - 1'i8
              inc s.stats.zFailDecs

  # Pass 3: Stencil-masked Lit Shading Pass (stencil == 0)
  for ti in 0 ..< s.numTris:
    let tri = s.tris[ti]
    var sx, sy, sz, iw: array[3, float32]
    if not projectTri(camVP, s.verts[tri.v0], s.verts[tri.v1], s.verts[tri.v2], sx, sy, sz, iw):
      continue
    let area = edgeFn(sx[0], sy[0], sx[1], sy[1], sx[2], sy[2])
    if area >= -1e-4'f32:
      continue
    let invArea = 1.0'f32 / area

    let minX = max(0, int(floor(min(sx[0], min(sx[1], sx[2])))))
    let maxX = min(FbW - 1, int(ceil(max(sx[0], max(sx[1], sx[2])))))
    let minY = max(0, int(floor(min(sy[0], min(sy[1], sy[2])))))
    let maxY = min(FbH - 1, int(ceil(max(sy[0], max(sy[1], sy[2])))))

    for y in minY .. maxY:
      let py = float32(y) + 0.5'f32
      for x in minX .. maxX:
        let px = float32(x) + 0.5'f32
        let b0 = edgeFn(sx[1], sy[1], sx[2], sy[2], px, py) * invArea
        let b1 = edgeFn(sx[2], sy[2], sx[0], sy[0], px, py) * invArea
        let b2 = edgeFn(sx[0], sy[0], sx[1], sy[1], px, py) * invArea
        if b0 >= 0.0'f32 and b1 >= 0.0'f32 and b2 >= 0.0'f32:
          let depth = b0 * sz[0] + b1 * sz[1] + b2 * sz[2]
          let idx = y * FbW + x
          if abs(depth - s.zbuf[idx]) <= 1e-4'f32:
            if s.stencil[idx] != 0'i8:
              inc s.stats.shadowedPixels
            else:
              inc s.stats.litPixels
              let pw0 = b0 * iw[0]
              let pw1 = b1 * iw[1]
              let pw2 = b2 * iw[2]
              let invSum = 1.0'f32 / (pw0 + pw1 + pw2)
              let w0 = pw0 * invSum
              let w1 = pw1 * invSum
              let w2 = pw2 * invSum
              let worldPos = s.verts[tri.v0] * w0 + s.verts[tri.v1] * w1 + s.verts[tri.v2] * w2
              let toL = lightPos - worldPos
              let dist2 = max(1.0'f32, dot(toL, toL))
              let ldir = norm(toL)
              let ndotl = max(0.0'f32, dot(tri.normal, ldir))
              let atten = 18.0'f32 / dist2
              let vdir = norm(camPos - worldPos)
              let hv = norm(ldir + vdir)
              let spec = pow(max(0.0'f32, dot(tri.normal, hv)), 24.0'f32) * 0.4'f32 * atten
              let lit = 0.22'f32 + ndotl * atten * 0.85'f32
              let p = idx * 4
              s.rgba[p + 0] = quantByte(tri.color.x * lit + spec)
              s.rgba[p + 1] = quantByte(tri.color.y * lit + spec)
              s.rgba[p + 2] = quantByte(tri.color.z * lit + spec)
