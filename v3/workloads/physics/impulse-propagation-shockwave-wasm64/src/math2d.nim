{.push checks: off.}

type
  Vec2* = object
    x*, y*: float32

  Rot* = object
    c*, s*: float32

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

proc dot*(a, b: Vec2): float32 {.inline.} =
  a.x * b.x + a.y * b.y

proc cross*(a, b: Vec2): float32 {.inline.} =
  a.x * b.y - a.y * b.x

proc crossSV*(s: float32, v: Vec2): Vec2 {.inline.} =
  Vec2(x: -s * v.y, y: s * v.x)

proc lenSq*(v: Vec2): float32 {.inline.} =
  v.x * v.x + v.y * v.y

proc absf*(x: float32): float32 {.inline.} =
  if x < 0.0'f32: -x else: x

proc minf*(a, b: float32): float32 {.inline.} =
  if a < b: a else: b

proc maxf*(a, b: float32): float32 {.inline.} =
  if a > b: a else: b

proc clampf*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo elif x > hi: hi else: x

proc sqrtf*(x: float32): float32 {.importc: "__builtin_sqrtf", nodecl.}
proc sinf*(x: float32): float32 {.importc: "__builtin_sinf", nodecl.}
proc cosf*(x: float32): float32 {.importc: "__builtin_cosf", nodecl.}

proc rotFromAngle*(ang: float32): Rot {.inline.} =
  # Simple minimax Taylor with range reduction
  const PI = 3.141592653589793'f32
  const TWO_PI = 6.283185307179586'f32
  var a = ang
  while a > PI: a -= TWO_PI
  while a < -PI: a += TWO_PI
  var signC = 1.0'f32
  var x = a
  if x > PI * 0.5'f32:
    x = PI - x
    signC = -1.0'f32
  elif x < -PI * 0.5'f32:
    x = -PI - x
    signC = -1.0'f32
  let x2 = x * x
  let c = signC * (1.0'f32 + x2 * (-0.5'f32 + x2 * (0.041666667'f32 - x2 * 0.001388889'f32)))
  let s = a * (1.0'f32 - a * a * 0.16666667'f32) # Wait: compute sin from cos + sign when small, or shift
  discard s
  # Accurate sin via phase-shifted polynomial
  var xs = a - PI * 0.5'f32
  while xs > PI: xs -= TWO_PI
  while xs < -PI: xs += TWO_PI
  var signS = 1.0'f32
  if xs > PI * 0.5'f32:
    xs = PI - xs
    signS = -1.0'f32
  elif xs < -PI * 0.5'f32:
    xs = -PI - xs
    signS = -1.0'f32
  let xs2 = xs * xs
  let sinVal = -signS * (1.0'f32 + xs2 * (-0.5'f32 + xs2 * (0.041666667'f32 - xs2 * 0.001388889'f32)))
  Rot(c: c, s: sinVal)

proc rotMulV*(r: Rot, v: Vec2): Vec2 {.inline.} =
  Vec2(x: r.c * v.x - r.s * v.y, y: r.s * v.x + r.c * v.y)

proc rotInvMulV*(r: Rot, v: Vec2): Vec2 {.inline.} =
  Vec2(x: r.c * v.x + r.s * v.y, y: -r.s * v.x + r.c * v.y)
