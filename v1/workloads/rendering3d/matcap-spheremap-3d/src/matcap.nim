import std/math

const
  MatcapSize* = 256
  FbW* = 96
  FbH* = 96

type
  Vec3* = object
    x*, y*, z*: float32

  Mat4* = object
    m*: array[16, float32]

  Vertex* = object
    pos*: Vec3
    normal*: Vec3
    tangent*: Vec3

  MatcapProfile* = enum
    mpClay
    mpBrushedMetal

  RgbF* = object
    r*, g*, b*: float32

proc v3*(x, y, z: float32): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc `+`*(a, b: Vec3): Vec3 {.inline.} = v3(a.x + b.x, a.y + b.y, a.z + b.z)
proc `-`*(a, b: Vec3): Vec3 {.inline.} = v3(a.x - b.x, a.y - b.y, a.z - b.z)
proc `*`*(a: Vec3, s: float32): Vec3 {.inline.} = v3(a.x * s, a.y * s, a.z * s)

proc dot*(a, b: Vec3): float32 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  v3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)

proc normalize*(a: Vec3): Vec3 {.inline.} =
  let l = sqrt(dot(a, a))
  if l < 1e-7'f32: return v3(0.0'f32, 0.0'f32, 1.0'f32)
  let inv = 1.0'f32 / l
  v3(a.x * inv, a.y * inv, a.z * inv)

proc clampF*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo elif x > hi: hi else: x

proc lerpF*(a, b, t: float32): float32 {.inline.} =
  a + (b - a) * t

proc packRgb*(r, g, b: float32): uint32 {.inline.} =
  let ir = uint32(clampF(r, 0.0'f32, 1.0'f32) * 255.0'f32 + 0.5'f32)
  let ig = uint32(clampF(g, 0.0'f32, 1.0'f32) * 255.0'f32 + 0.5'f32)
  let ib = uint32(clampF(b, 0.0'f32, 1.0'f32) * 255.0'f32 + 0.5'f32)
  (0xFF'u32 shl 24) or (ib shl 16) or (ig shl 8) or ir

proc buildMatcap*(profile: MatcapProfile): seq[RgbF] =
  result = newSeq[RgbF](MatcapSize * MatcapSize)
  let keyDir = normalize(v3(-0.45'f32, 0.62'f32, 0.64'f32))
  let rimDir = normalize(v3(0.65'f32, 0.35'f32, -0.67'f32))
  let halfKey = normalize(keyDir + v3(0.0'f32, 0.0'f32, 1.0'f32))
  let anisoDir = normalize(v3(0.25'f32, 0.92'f32, 0.29'f32))

  for y in 0 ..< MatcapSize:
    let ny = 1.0'f32 - 2.0'f32 * ((float32(y) + 0.5'f32) / float32(MatcapSize))
    for x in 0 ..< MatcapSize:
      let nx = 2.0'f32 * ((float32(x) + 0.5'f32) / float32(MatcapSize)) - 1.0'f32
      let r2 = nx * nx + ny * ny
      var n: Vec3
      if r2 >= 1.0'f32:
        let inv = 1.0'f32 / sqrt(r2)
        n = v3(nx * inv, ny * inv, 0.0'f32)
      else:
        n = v3(nx, ny, sqrt(1.0'f32 - r2))

      let ndotl = max(dot(n, keyDir), 0.0'f32)
      let rim = pow(1.0'f32 - max(n.z, 0.0'f32), 2.4'f32) * max(dot(n, rimDir) * 0.5'f32 + 0.5'f32, 0.0'f32)

      var c: RgbF
      case profile
      of mpClay:
        # Warm sculptural terracotta clay with cool bounce and chalky key highlight
        let hemi = 0.5'f32 + 0.5'f32 * n.y
        let spec = pow(max(dot(n, halfKey), 0.0'f32), 14.0'f32) * 0.16'f32
        let bounce = max(-n.y, 0.0'f32) * 0.18'f32
        c.r = 0.54'f32 * (0.28'f32 + 0.72'f32 * ndotl) + 0.10'f32 * hemi + 0.24'f32 * rim + spec + 0.06'f32 * bounce
        c.g = 0.29'f32 * (0.26'f32 + 0.70'f32 * ndotl) + 0.11'f32 * hemi + 0.20'f32 * rim + spec + 0.08'f32 * bounce
        c.b = 0.21'f32 * (0.24'f32 + 0.66'f32 * ndotl) + 0.14'f32 * hemi + 0.22'f32 * rim + spec + 0.12'f32 * bounce
      of mpBrushedMetal:
        # Brushed steel sphere map with circumferential micro-grooves & stretched anisotropic band
        let phi = float32(arctan2(float64(ny), float64(nx)))
        let rad = sqrt(min(r2, 1.0'f32))
        let groove = 0.92'f32 + 0.08'f32 * sin(rad * 140.0'f32 + 0.4'f32 * sin(phi * 5.0'f32))
        let refl = normalize(v3(2.0'f32 * n.z * n.x, 2.0'f32 * n.z * n.y, 2.0'f32 * n.z * n.z - 1.0'f32))
        let horizon = clampF(refl.y * 0.5'f32 + 0.5'f32, 0.0'f32, 1.0'f32)
        let sky = lerpF(0.18'f32, 0.88'f32, pow(horizon, 1.8'f32))
        let dotTH = dot(normalize(v3(-ny, nx, 0.05'f32)), anisoDir)
        let sinTH = sqrt(max(0.0'f32, 1.0'f32 - dotTH * dotTH))
        let aniso = pow(sinTH, 22.0'f32) * 0.72'f32
        let spec = pow(max(dot(n, halfKey), 0.0'f32), 48.0'f32) * 0.55'f32
        c.r = (0.34'f32 * sky + 0.26'f32 * ndotl + aniso + spec + 0.18'f32 * rim) * groove
        c.g = (0.37'f32 * sky + 0.28'f32 * ndotl + aniso * 0.97'f32 + spec + 0.20'f32 * rim) * groove
        c.b = (0.44'f32 * sky + 0.31'f32 * ndotl + aniso * 0.94'f32 + spec + 0.24'f32 * rim) * groove

      result[y * MatcapSize + x] = c

proc sampleMatcap*(mc: seq[RgbF], nx, ny: float32): RgbF {.inline.} =
  let u = clampF(nx * 0.49'f32 + 0.5'f32, 0.0'f32, 0.999'f32) * float32(MatcapSize - 1)
  let v = clampF(-ny * 0.49'f32 + 0.5'f32, 0.0'f32, 0.999'f32) * float32(MatcapSize - 1)
  let x0 = int(u)
  let y0 = int(v)
  let x1 = min(x0 + 1, MatcapSize - 1)
  let y1 = min(y0 + 1, MatcapSize - 1)
  let tx = u - float32(x0)
  let ty = v - float32(y0)

  let c00 = mc[y0 * MatcapSize + x0]
  let c10 = mc[y0 * MatcapSize + x1]
  let c01 = mc[y1 * MatcapSize + x0]
  let c11 = mc[y1 * MatcapSize + x1]

  RgbF(
    r: lerpF(lerpF(c00.r, c10.r, tx), lerpF(c01.r, c11.r, tx), ty),
    g: lerpF(lerpF(c00.g, c10.g, tx), lerpF(c01.g, c11.g, tx), ty),
    b: lerpF(lerpF(c00.b, c10.b, tx), lerpF(c01.b, c11.b, tx), ty)
  )

proc buildSculptedTorus*(verts: var seq[Vertex], indices: var seq[uint32]) =
  const
    MajSegs = 32
    MinSegs = 24
    R = 1.05'f32
    rBase = 0.42'f32
  verts = newSeq[Vertex]((MajSegs + 1) * (MinSegs + 1))
  indices = newSeqOfCap[uint32](MajSegs * MinSegs * 6)

  for i in 0 .. MajSegs:
    let u = float32(i) / float32(MajSegs) * 2.0'f32 * float32(PI)
    let cu = cos(u)
    let su = sin(u)
    for j in 0 .. MinSegs:
      let v = float32(j) / float32(MinSegs) * 2.0'f32 * float32(PI)
      let cv = cos(v)
      let sv = sin(v)
      # Sculpted twisted rib modulation
      let rib = 1.0'f32 + 0.14'f32 * sin(3.0'f32 * u + 2.0'f32 * v)
      let rad = rBase * rib
      let ring = R + rad * cv
      let p = v3(ring * cu, rad * sv, ring * su)
      let tangU = normalize(v3(-su, 0.0'f32, cu))
      let tangV = normalize(v3(-sv * cu, cv, -sv * su))
      let norm = normalize(cross(tangV, tangU))
      verts[i * (MinSegs + 1) + j] = Vertex(pos: p, normal: norm, tangent: tangU)

  for i in 0 ..< MajSegs:
    for j in 0 ..< MinSegs:
      let i0 = uint32(i * (MinSegs + 1) + j)
      let i1 = i0 + 1'u32
      let i2 = uint32((i + 1) * (MinSegs + 1) + j)
      let i3 = i2 + 1'u32
      indices.add(i0); indices.add(i2); indices.add(i1)
      indices.add(i1); indices.add(i2); indices.add(i3)

proc mat4Mul*(a, b: Mat4): Mat4 =
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var s = 0.0'f32
      for k in 0 ..< 4:
        s += a.m[k * 4 + row] * b.m[col * 4 + k]
      result.m[col * 4 + row] = s

proc mat4MulV4*(a: Mat4, p: Vec3, w: float32): tuple[x, y, z, w: float32] {.inline.} =
  (
    a.m[0]*p.x + a.m[4]*p.y + a.m[8]*p.z + a.m[12]*w,
    a.m[1]*p.x + a.m[5]*p.y + a.m[9]*p.z + a.m[13]*w,
    a.m[2]*p.x + a.m[6]*p.y + a.m[10]*p.z + a.m[14]*w,
    a.m[3]*p.x + a.m[7]*p.y + a.m[11]*p.z + a.m[15]*w
  )

proc mat4LookAt*(eye, center, up: Vec3): Mat4 =
  let f = normalize(center - eye)
  let s = normalize(cross(f, up))
  let u = cross(s, f)
  result.m[0] = s.x;  result.m[4] = s.y;  result.m[8] = s.z;   result.m[12] = -dot(s, eye)
  result.m[1] = u.x;  result.m[5] = u.y;  result.m[9] = u.z;   result.m[13] = -dot(u, eye)
  result.m[2] = -f.x; result.m[6] = -f.y; result.m[10] = -f.z; result.m[14] = dot(f, eye)
  result.m[3] = 0;    result.m[7] = 0;    result.m[11] = 0;    result.m[15] = 1

proc mat4Perspective*(fovy, aspect, znear, zfar: float32): Mat4 =
  let f = 1.0'f32 / float32(tan(float64(fovy * 0.5'f32)))
  result.m[0] = f / aspect
  result.m[5] = f
  result.m[10] = (zfar + znear) / (znear - zfar)
  result.m[11] = -1.0'f32
  result.m[14] = (2.0'f32 * zfar * znear) / (znear - zfar)

proc edgeFn(ax, ay, bx, by, cx, cy: float32): float32 {.inline.} =
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

proc renderMatcapFrame*(
  verts: seq[Vertex],
  indices: seq[uint32],
  mc: seq[RgbF],
  profile: MatcapProfile,
  view: Mat4,
  vp: Mat4,
  rgba: var seq[uint32],
  zbuf: var seq[float32]
) =
  for i in 0 ..< FbW * FbH:
    rgba[i] = 0xFF1A1816'u32
    zbuf[i] = 1e9'f32

  let halfW = 0.5'f32 * float32(FbW)
  let halfH = 0.5'f32 * float32(FbH)
  let anisoLight = normalize(v3(-0.35'f32, 0.55'f32, 0.75'f32))
  let anisoHalf = normalize(anisoLight + v3(0.0'f32, 0.0'f32, 1.0'f32))

  var t = 0
  while t < len(indices):
    let v0 = verts[indices[t]]
    let v1 = verts[indices[t + 1]]
    let v2 = verts[indices[t + 2]]
    t += 3

    let c0 = mat4MulV4(vp, v0.pos, 1.0'f32)
    let c1 = mat4MulV4(vp, v1.pos, 1.0'f32)
    let c2 = mat4MulV4(vp, v2.pos, 1.0'f32)
    if c0.w <= 0.1'f32 or c1.w <= 0.1'f32 or c2.w <= 0.1'f32: continue

    let iw0 = 1.0'f32 / c0.w
    let iw1 = 1.0'f32 / c1.w
    let iw2 = 1.0'f32 / c2.w

    let sx0 = (c0.x * iw0 + 1.0'f32) * halfW
    let sy0 = (1.0'f32 - c0.y * iw0) * halfH
    let sz0 = c0.z * iw0

    let sx1 = (c1.x * iw1 + 1.0'f32) * halfW
    let sy1 = (1.0'f32 - c1.y * iw1) * halfH
    let sz1 = c1.z * iw1

    let sx2 = (c2.x * iw2 + 1.0'f32) * halfW
    let sy2 = (1.0'f32 - c2.y * iw2) * halfH
    let sz2 = c2.z * iw2

    let area = edgeFn(sx0, sy0, sx1, sy1, sx2, sy2)
    if area > -1e-4'f32: continue
    let invArea = 1.0'f32 / area

    let vn0 = mat4MulV4(view, v0.normal, 0.0'f32)
    let vn1 = mat4MulV4(view, v1.normal, 0.0'f32)
    let vn2 = mat4MulV4(view, v2.normal, 0.0'f32)

    let vt0 = mat4MulV4(view, v0.tangent, 0.0'f32)
    let vt1 = mat4MulV4(view, v1.tangent, 0.0'f32)
    let vt2 = mat4MulV4(view, v2.tangent, 0.0'f32)

    var minX = int(floor(min(sx0, min(sx1, sx2))))
    var maxX = int(floor(max(sx0, max(sx1, sx2)))) + 1
    var minY = int(floor(min(sy0, min(sy1, sy2))))
    var maxY = int(floor(max(sy0, max(sy1, sy2)))) + 1
    if maxX < 0 or minX >= FbW or maxY < 0 or minY >= FbH: continue
    if minX < 0: minX = 0
    if maxX >= FbW: maxX = FbW - 1
    if minY < 0: minY = 0
    if maxY >= FbH: maxY = FbH - 1

    for py in minY .. maxY:
      let fy = float32(py) + 0.5'f32
      for px in minX .. maxX:
        let fx = float32(px) + 0.5'f32
        let w0 = edgeFn(sx1, sy1, sx2, sy2, fx, fy)
        let w1 = edgeFn(sx2, sy2, sx0, sy0, fx, fy)
        let w2 = edgeFn(sx0, sy0, sx1, sy1, fx, fy)
        if w0 > 0.0'f32 or w1 > 0.0'f32 or w2 > 0.0'f32: continue

        let b0 = w0 * invArea
        let b1 = w1 * invArea
        let b2 = w2 * invArea

        let depth = b0 * sz0 + b1 * sz1 + b2 * sz2
        if depth < -1.0'f32 or depth > 1.0'f32: continue
        let pidx = py * FbW + px
        if depth >= zbuf[pidx]: continue
        zbuf[pidx] = depth

        let w = 1.0'f32 / (b0 * iw0 + b1 * iw1 + b2 * iw2)
        let nView = normalize(v3(
          (b0 * vn0.x * iw0 + b1 * vn1.x * iw1 + b2 * vn2.x * iw2) * w,
          (b0 * vn0.y * iw0 + b1 * vn1.y * iw1 + b2 * vn2.y * iw2) * w,
          (b0 * vn0.z * iw0 + b1 * vn1.z * iw1 + b2 * vn2.z * iw2) * w
        ))
        let tView = normalize(v3(
          (b0 * vt0.x * iw0 + b1 * vt1.x * iw1 + b2 * vt2.x * iw2) * w,
          (b0 * vt0.y * iw0 + b1 * vt1.y * iw1 + b2 * vt2.y * iw2) * w,
          (b0 * vt0.z * iw0 + b1 * vt1.z * iw1 + b2 * vt2.z * iw2) * w
        ))

        var mcCol = sampleMatcap(mc, nView.x, nView.y)
        if profile == mpBrushedMetal:
          # View-space tangent-shift anisotropic specular overlay
          let tShift = normalize(tView + nView * 0.12'f32)
          let dotTH = dot(tShift, anisoHalf)
          let sinTH = sqrt(max(0.0'f32, 1.0'f32 - dotTH * dotTH))
          let highlight = pow(sinTH, 36.0'f32) * 0.32'f32
          mcCol.r += highlight
          mcCol.g += highlight * 0.98'f32
          mcCol.b += highlight * 0.94'f32

        rgba[pidx] = packRgb(mcCol.r, mcCol.g, mcCol.b)
