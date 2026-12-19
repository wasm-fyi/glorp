{.push checks: off.}

const
  PI32* = 3.14159265358979323846'f32
  TWO_PI32* = 6.28318530717958647692'f32
  HALF_PI32* = 1.57079632679489661923'f32

type
  Vec2* = object
    x*, y*: float32

  Rot* = object
    c*, s*: float32

  Transform* = object
    p*: Vec2
    q*: Rot

proc f32ToBits*(f: float32): uint32 {.inline.} =
  cast[uint32](f)

proc bitsToF32*(u: uint32): float32 {.inline.} =
  cast[float32](u)

proc canonicalBits*(f: float32): uint32 {.inline.} =
  let c = f + 0.0'f32
  cast[uint32](c)

proc abs32*(x: float32): float32 {.inline.} =
  bitsToF32(f32ToBits(x) and 0x7FFFFFFF'u32)

proc min32*(a, b: float32): float32 {.inline.} =
  if a < b: a else: b

proc max32*(a, b: float32): float32 {.inline.} =
  if a > b: a else: b

proc clamp32*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo
  elif x > hi: hi
  else: x

# Deterministic IEEE-754 f32 sqrt (zero libm imports)
proc sqrt32*(x: float32): float32 =
  if x <= 0.0'f32:
    return 0.0'f32
  let i = f32ToBits(x)
  var y = bitsToF32((i shr 1) + 0x1FC00000'u32)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  y = 0.5'f32 * (y + x / y)
  return y

proc sin32*(x: float32): float32 =
  let k = int32(x / TWO_PI32)
  var r = x - float32(k) * TWO_PI32
  if r > PI32: r -= TWO_PI32
  if r < -PI32: r += TWO_PI32
  if r > HALF_PI32: r = PI32 - r
  if r < -HALF_PI32: r = -PI32 - r
  let r2 = r * r
  return r * (1.0'f32 + r2 * (-0.16666667'f32 + r2 * (0.008333331'f32 + r2 * (-0.000198409'f32))))

proc cos32*(x: float32): float32 {.inline.} =
  sin32(x + HALF_PI32)

proc v2*(x, y: float32): Vec2 {.inline.} =
  Vec2(x: x, y: y)

proc `+`*(a, b: Vec2): Vec2 {.inline.} =
  Vec2(x: a.x + b.x, y: a.y + b.y)

proc `-`*(a, b: Vec2): Vec2 {.inline.} =
  Vec2(x: a.x - b.x, y: a.y - b.y)

proc `-`*(a: Vec2): Vec2 {.inline.} =
  Vec2(x: -a.x, y: -a.y)

proc `*`*(a: Vec2, s: float32): Vec2 {.inline.} =
  Vec2(x: a.x * s, y: a.y * s)

proc `*`*(s: float32, a: Vec2): Vec2 {.inline.} =
  Vec2(x: a.x * s, y: a.y * s)

proc dot*(a, b: Vec2): float32 {.inline.} =
  a.x * b.x + a.y * b.y

proc cross*(a, b: Vec2): float32 {.inline.} =
  a.x * b.y - a.y * b.x

proc crossSV*(s: float32, v: Vec2): Vec2 {.inline.} =
  Vec2(x: -s * v.y, y: s * v.x)

proc crossVS*(v: Vec2, s: float32): Vec2 {.inline.} =
  Vec2(x: s * v.y, y: -s * v.x)

proc lenSq*(v: Vec2): float32 {.inline.} =
  v.x * v.x + v.y * v.y

proc len*(v: Vec2): float32 {.inline.} =
  sqrt32(v.x * v.x + v.y * v.y)

proc norm*(v: Vec2): Vec2 {.inline.} =
  let l2 = lenSq(v)
  if l2 <= 1e-12'f32:
    return v2(1.0'f32, 0.0'f32)
  let inv = 1.0'f32 / sqrt32(l2)
  v2(v.x * inv, v.y * inv)

proc rotFromAngle*(a: float32): Rot {.inline.} =
  Rot(c: cos32(a), s: sin32(a))

proc rotNorm*(r: Rot): Rot {.inline.} =
  let l2 = r.c * r.c + r.s * r.s
  if l2 <= 1e-12'f32:
    return Rot(c: 1.0'f32, s: 0.0'f32)
  let inv = 1.0'f32 / sqrt32(l2)
  Rot(c: r.c * inv, s: r.s * inv)

# Small-angle quaternion-like rotation integration in 2D (Box2D v3 style)
proc rotIntegrate*(r: Rot, deltaAngle: float32): Rot {.inline.} =
  let c = r.c - deltaAngle * r.s
  let s = r.s + deltaAngle * r.c
  let inv = 1.0'f32 / sqrt32(c * c + s * s + 1e-12'f32)
  Rot(c: c * inv, s: s * inv)

proc rotMulV*(q: Rot, v: Vec2): Vec2 {.inline.} =
  Vec2(x: q.c * v.x - q.s * v.y, y: q.s * v.x + q.c * v.y)

proc rotInvMulV*(q: Rot, v: Vec2): Vec2 {.inline.} =
  Vec2(x: q.c * v.x + q.s * v.y, y: -q.s * v.x + q.c * v.y)

proc rotRelAngle*(qa, qb: Rot): float32 {.inline.} =
  # Relative small-angle sine/cosine approximation: sin(b - a) = sb*ca - cb*sa
  let s = qb.s * qa.c - qb.c * qa.s
  let c = qb.c * qa.c + qb.s * qa.s
  # Fast accurate atan2 approximation for angles in [-pi, pi]
  let absS = abs32(s)
  let absC = abs32(c)
  var ang: float32
  if absC >= absS:
    let t = s / (absC + 1e-9'f32)
    let t2 = t * t
    ang = t * (0.9998660'f32 + t2 * (-0.3302995'f32 + t2 * (0.1801410'f32 - t2 * 0.0851330'f32)))
    if c < 0.0'f32:
      ang = if s >= 0.0'f32: PI32 - ang else: -PI32 - ang
  else:
    let t = c / (absS + 1e-9'f32)
    let t2 = t * t
    let a = t * (0.9998660'f32 + t2 * (-0.3302995'f32 + t2 * (0.1801410'f32 - t2 * 0.0851330'f32)))
    ang = if s >= 0.0'f32: HALF_PI32 - a else: -HALF_PI32 - a
  return ang

proc mix64*(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9E3779B97F4A7C15'u64
  x = (x xor (x shr 30)) * 0xBF58476D1CE4E5B9'u64
  x = (x xor (x shr 27)) * 0x94D049BB133111EB'u64
  return x xor (x shr 31)
