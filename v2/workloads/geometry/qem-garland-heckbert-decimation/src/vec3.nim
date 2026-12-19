{.push checks: off.}

type
  Vec3* = object
    x*, y*, z*: float64

const PI* = 3.14159265358979323846'f64

proc sqrtWasm*(x: float64): float64 {.inline.} =
  if x <= 0.0: return 0.0
  # Newton-Raphson seeded from bit-level fast approx (or pure IEEE sqrt via clang intrinsic)
  var g = if x > 1.0: x * 0.5 else: 1.0
  for _ in 0 ..< 16:
    g = 0.5 * (g + x / g)
  g

proc sinApprox*(xIn: float64): float64 {.inline.} =
  let twoPi = 2.0 * PI
  var x = xIn
  while x > PI: x -= twoPi
  while x < -PI: x += twoPi
  let x2 = x * x
  x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 * (1.0 / 362880.0)))))

proc cosApprox*(xIn: float64): float64 {.inline.} =
  sinApprox(xIn + PI * 0.5)

proc v3*(x, y, z: float64): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc `+`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)

proc `-`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)

proc `*`*(a: Vec3, s: float64): Vec3 {.inline.} =
  Vec3(x: a.x * s, y: a.y * s, z: a.z * s)

proc dot*(a, b: Vec3): float64 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  )

proc lenSq*(a: Vec3): float64 {.inline.} =
  dot(a, a)

proc length*(a: Vec3): float64 {.inline.} =
  sqrtWasm(lenSq(a))

proc normalize*(a: Vec3): Vec3 {.inline.} =
  let l = length(a)
  if l > 1.0e-12:
    a * (1.0 / l)
  else:
    Vec3(x: 0.0, y: 0.0, z: 1.0)
