{.push checks: off.}

const
  PI* = 3.1415926535897932'f32
  INV_PI* = 0.3183098861837907'f32

type
  Vec3* = object
    x*, y*, z*: float32

  DisneyMat* = object
    baseColor*: Vec3
    metallic*: float32
    roughness*: float32
    anisotropic*: float32
    specular*: float32
    specularTint*: float32
    sheen*: float32
    sheenTint*: float32
    clearcoat*: float32
    clearcoatGloss*: float32
    subsurface*: float32

  LightSource* = object
    dir*: Vec3
    radiance*: Vec3

proc v3*(x, y, z: float32): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc `+`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)

proc `-`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)

proc `*`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x * b.x, y: a.y * b.y, z: a.z * b.z)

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

proc lerp*(a, b, t: float32): float32 {.inline.} =
  a + (b - a) * t

proc lerpV3*(a, b: Vec3, t: float32): Vec3 {.inline.} =
  Vec3(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), z: lerp(a.z, b.z, t))

proc clampF*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo elif x > hi: hi else: x

proc absF*(x: float32): float32 {.inline.} =
  if x < 0.0'f32: -x else: x

proc sqrtF*(x: float32): float32 {.inline.} =
  if x <= 0.0'f32: return 0.0'f32
  var i = cast[uint32](x)
  var y = cast[float32]((i shr 1) + 0x1FC00000'u32)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  return y

proc norm*(a: Vec3): Vec3 {.inline.} =
  let l2 = dot(a, a)
  if l2 <= 1e-20'f32: return v3(0.0'f32, 1.0'f32, 0.0'f32)
  let inv = 1.0'f32 / sqrtF(l2)
  v3(a.x * inv, a.y * inv, a.z * inv)

proc expF*(x_in: float32): float32 =
  var x = clampF(x_in, -80.0'f32, 80.0'f32)
  const LN2 = 0.6931471805599453'f32
  let k = int32(x / LN2 + (if x >= 0.0'f32: 0.5'f32 else: -0.5'f32))
  let r = x - float32(k) * LN2
  var term = 1.0'f32
  var sum = 1.0'f32
  for i in 1..10:
    term *= r / float32(i)
    sum += term
  # Scale by 2^k via IEEE-754 exponent adjustment
  var kk = k
  while kk > 0:
    sum *= 2.0'f32
    kk -= 1
  while kk < 0:
    sum *= 0.5'f32
    kk += 1
  return sum

proc lnF*(x_in: float32): float32 =
  if x_in <= 1e-30'f32: return -69.0'f32
  var x = x_in
  var e: int32 = 0
  while x >= 1.41421356'f32:
    x *= 0.5'f32
    e += 1
  while x < 0.70710678'f32:
    x *= 2.0'f32
    e -= 1
  let t = (x - 1.0'f32) / (x + 1.0'f32)
  let t2 = t * t
  var term = t
  var sum = t
  for k in 1..8:
    term *= t2
    sum += term / float32(2 * k + 1)
  const LN2 = 0.6931471805599453'f32
  return 2.0'f32 * sum + float32(e) * LN2

proc powF*(b, e: float32): float32 {.inline.} =
  if e == 0.0'f32: return 1.0'f32
  if b <= 0.0'f32: return 0.0'f32
  return expF(e * lnF(b))

proc schlick*(u: float32): float32 {.inline.} =
  let m = clampF(1.0'f32 - u, 0.0'f32, 1.0'f32)
  let m2 = m * m
  m2 * m2 * m

proc makeTangentFrame*(n: Vec3): tuple[t, b: Vec3] {.inline.} =
  let up = if absF(n.y) < 0.99'f32: v3(0.0'f32, 1.0'f32, 0.0'f32) else: v3(1.0'f32, 0.0'f32, 0.0'f32)
  let t = norm(cross(up, n))
  let b = cross(n, t)
  (t, b)
