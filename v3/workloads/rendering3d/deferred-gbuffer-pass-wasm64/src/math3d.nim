import std/math

type
  Vec3* = object
    x*, y*, z*: float32

  Vec4* = object
    x*, y*, z*, w*: float32

  Mat4* = array[16, float32]

proc v3*(x, y, z: float32): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc `+`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)

proc `-`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)

proc `*`*(a: Vec3, s: float32): Vec3 {.inline.} =
  Vec3(x: a.x * s, y: a.y * s, z: a.z * s)

proc dot*(a, b: Vec3): float32 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  )

proc normalize*(v: Vec3): Vec3 {.inline.} =
  let l2 = dot(v, v)
  if l2 < 1e-12'f32:
    return Vec3(x: 0.0'f32, y: 0.0'f32, z: 1.0'f32)
  let inv = 1.0'f32 / sqrt(l2)
  Vec3(x: v.x * inv, y: v.y * inv, z: v.z * inv)

proc mat4Mul*(a, b: Mat4): Mat4 =
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      result[col * 4 + row] =
        a[0 * 4 + row] * b[col * 4 + 0] +
        a[1 * 4 + row] * b[col * 4 + 1] +
        a[2 * 4 + row] * b[col * 4 + 2] +
        a[3 * 4 + row] * b[col * 4 + 3]

proc mulVec4*(m: Mat4, v: Vec4): Vec4 {.inline.} =
  Vec4(
    x: m[0] * v.x + m[4] * v.y + m[8] * v.z + m[12] * v.w,
    y: m[1] * v.x + m[5] * v.y + m[9] * v.z + m[13] * v.w,
    z: m[2] * v.x + m[6] * v.y + m[10] * v.z + m[14] * v.w,
    w: m[3] * v.x + m[7] * v.y + m[11] * v.z + m[15] * v.w
  )

proc mulDir*(m: Mat4, v: Vec3): Vec3 {.inline.} =
  Vec3(
    x: m[0] * v.x + m[4] * v.y + m[8] * v.z,
    y: m[1] * v.x + m[5] * v.y + m[9] * v.z,
    z: m[2] * v.x + m[6] * v.y + m[10] * v.z
  )

proc mat4LookAt*(eye, target, up: Vec3): Mat4 =
  let f = normalize(target - eye)
  let s = normalize(cross(f, up))
  let u = cross(s, f)
  [
    s.x, u.x, -f.x, 0.0'f32,
    s.y, u.y, -f.y, 0.0'f32,
    s.z, u.z, -f.z, 0.0'f32,
    -dot(s, eye), -dot(u, eye), dot(f, eye), 1.0'f32
  ]

proc mat4Perspective*(fovY, aspect, nearZ, farZ: float32): Mat4 =
  let half = float64(fovY) * 0.5
  let f = float32(cos(half) / sin(half))
  let nf = 1.0'f32 / (nearZ - farZ)
  [
    f / aspect, 0.0'f32, 0.0'f32, 0.0'f32,
    0.0'f32, f, 0.0'f32, 0.0'f32,
    0.0'f32, 0.0'f32, (farZ + nearZ) * nf, -1.0'f32,
    0.0'f32, 0.0'f32, 2.0'f32 * farZ * nearZ * nf, 0.0'f32
  ]

proc roundSnap(x: float32): float32 {.inline.} =
  if x >= 0.0'f32: float32(int32(x + 0.5'f32))
  else: float32(int32(x - 0.5'f32))

# Compact 32-bit octahedral normal encoding (2x int16 snorm)
proc octWrap(x, y: float32): (float32, float32) {.inline.} =
  let sx = if x >= 0.0'f32: 1.0'f32 else: -1.0'f32
  let sy = if y >= 0.0'f32: 1.0'f32 else: -1.0'f32
  ((1.0'f32 - abs(y)) * sx, (1.0'f32 - abs(x)) * sy)

proc encodeOct*(n: Vec3): (int16, int16) {.inline.} =
  let l1 = abs(n.x) + abs(n.y) + abs(n.z)
  let inv = if l1 > 1e-8'f32: 1.0'f32 / l1 else: 1.0'f32
  var ox = n.x * inv
  var oy = n.y * inv
  if n.z < 0.0'f32:
    let w = octWrap(ox, oy)
    ox = w[0]
    oy = w[1]
  let qx = clamp(roundSnap(ox * 32767.0'f32), -32767.0'f32, 32767.0'f32)
  let qy = clamp(roundSnap(oy * 32767.0'f32), -32767.0'f32, 32767.0'f32)
  (int16(qx), int16(qy))

proc decodeOct*(ex, ey: int16): Vec3 {.inline.} =
  let fx = float32(ex) * (1.0'f32 / 32767.0'f32)
  let fy = float32(ey) * (1.0'f32 / 32767.0'f32)
  var n = Vec3(x: fx, y: fy, z: 1.0'f32 - abs(fx) - abs(fy))
  if n.z < 0.0'f32:
    let w = octWrap(n.x, n.y)
    n.x = w[0]
    n.y = w[1]
  normalize(n)
