{.push checks: off.}

const
  PI* = 3.1415926535897932'f32
  TWO_PI* = 6.2831853071795865'f32
  INV_PI* = 0.3183098861837907'f32
  GOLDEN_ANGLE* = 2.3999632297286533'f32

  # Real Spherical Harmonics normalization constants (Order 0, 1, 2)
  SH_C0*   = 0.28209479'f32  # 1 / (2*sqrt(pi))
  SH_C1*   = 0.48860251'f32  # sqrt(3/(4*pi))
  SH_C2_0* = 1.09254843'f32  # sqrt(15/(4*pi))
  SH_C2_1* = 0.31539157'f32  # sqrt(5/(16*pi))
  SH_C2_2* = 0.54627422'f32  # sqrt(15/(16*pi))

  # Ramamoorthi-Hanrahan irradiance cosine convolution weights A_l
  A0_COS* = PI
  A1_COS* = (2.0'f32 * PI) / 3.0'f32
  A2_COS* = PI * 0.25'f32

type
  Vec3* = object
    x*, y*, z*: float32

  # Padded to 12 floats per channel for 3x4 SIMD128 dot products
  ShProbe* = object
    r*: array[12, float32]
    g*: array[12, float32]
    b*: array[12, float32]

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

proc cosF*(x_in: float32): float32 =
  var x = x_in
  let turns = int32(x / TWO_PI)
  x -= float32(turns) * TWO_PI
  if x > PI: x -= TWO_PI
  if x < -PI: x += TWO_PI
  var sign = 1.0'f32
  if x > PI * 0.5'f32:
    x = PI - x
    sign = -1.0'f32
  elif x < -PI * 0.5'f32:
    x = -PI - x
    sign = -1.0'f32
  let x2 = x * x
  sign * (1.0'f32 + x2 * (-0.5'f32 + x2 * (0.041666667'f32 + x2 * (-0.0013888889'f32 + x2 * 0.000024801587'f32))))

proc sinF*(x: float32): float32 {.inline.} =
  cosF(x - PI * 0.5'f32)

proc fibonacciSphereDir*(idx, total: int): Vec3 {.inline.} =
  let y = 1.0'f32 - (float32(idx) + 0.5'f32) * (2.0'f32 / float32(total))
  let r = sqrtF(clampF(1.0'f32 - y * y, 0.0'f32, 1.0'f32))
  let phi = GOLDEN_ANGLE * float32(idx)
  v3(cosF(phi) * r, y, sinF(phi) * r)

proc evalSHBasis9*(d: Vec3, outY: var array[12, float32]) {.inline.} =
  outY[0] = SH_C0
  outY[1] = SH_C1 * d.y
  outY[2] = SH_C1 * d.z
  outY[3] = SH_C1 * d.x
  outY[4] = SH_C2_0 * d.x * d.y
  outY[5] = SH_C2_0 * d.y * d.z
  outY[6] = SH_C2_1 * (3.0'f32 * d.z * d.z - 1.0'f32)
  outY[7] = SH_C2_0 * d.x * d.z
  outY[8] = SH_C2_2 * (d.x * d.x - d.y * d.y)
  outY[9] = 0.0'f32
  outY[10] = 0.0'f32
  outY[11] = 0.0'f32
