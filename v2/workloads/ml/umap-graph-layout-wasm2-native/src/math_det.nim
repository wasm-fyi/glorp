{.push checks: off.}

const
  PI* = 3.14159265358979323846'f64
  TWO_PI* = 6.28318530717958647692'f64
  HALF_PI* = 1.57079632679489661923'f64
  LN2* = 0.69314718055994530942'f64

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc uniform01*(state: var uint64): float64 {.inline.} =
  let r = splitmix64(state) shr 11
  float64(r) * (1.0 / 9007199254740992.0)

proc fabsDet*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc clampDet*(x, lo, hi: float64): float64 {.inline.} =
  if x < lo: lo
  elif x > hi: hi
  else: x

proc sqrtDet*(x: float64): float64 =
  if x <= 0.0:
    return 0.0
  var g = if x > 1.0: x * 0.5 else: 1.0
  # Scale initial guess by power of 2 for wide dynamic range
  var t = x
  var s = 1.0
  while t > 4.0:
    t *= 0.25
    s *= 2.0
  while t > 0.0 and t < 0.25:
    t *= 4.0
    s *= 0.5
  g = s * (0.5 + 0.5 * t)
  for _ in 0 ..< 10:
    g = 0.5 * (g + x / g)
  g

proc reducePi(x: float64): float64 {.inline.} =
  let k = int64(x / TWO_PI)
  var r = x - float64(k) * TWO_PI
  while r > PI: r -= TWO_PI
  while r < -PI: r += TWO_PI
  r

proc sinDet*(x: float64): float64 =
  var r = reducePi(x)
  if r > HALF_PI: r = PI - r
  elif r < -HALF_PI: r = -PI - r
  let r2 = r * r
  var term = r
  var sum = r
  for k in 1 .. 9:
    term *= -r2 / float64((2 * k) * (2 * k + 1))
    sum += term
  sum

proc cosDet*(x: float64): float64 =
  sinDet(x + HALF_PI)

proc expDet*(x: float64): float64 =
  if x > 45.0: return 3.4934271057485095e19
  if x < -45.0: return 0.0
  var k = int32(x / LN2 + (if x >= 0.0: 0.5 else: -0.5))
  let r = x - float64(k) * LN2
  var term = 1.0
  var sum = 1.0
  for i in 1 .. 14:
    term *= r / float64(i)
    sum += term
  while k > 0:
    sum *= 2.0
    dec k
  while k < 0:
    sum *= 0.5
    inc k
  sum

proc logDet*(x: float64): float64 =
  if x <= 0.0:
    return -1e30
  var v = x
  var e = 0
  while v >= 2.0:
    v *= 0.5
    inc e
  while v < 1.0:
    v *= 2.0
    dec e
  # atanh series for ln(v): v in [1, 2)
  let u = (v - 1.0) / (v + 1.0)
  let u2 = u * u
  var term = u
  var sum = u
  for k in 1 .. 12:
    term *= u2
    sum += term / float64(2 * k + 1)
  2.0 * sum + float64(e) * LN2

proc powDet*(base, exponent: float64): float64 =
  if base <= 0.0:
    return 0.0
  expDet(exponent * logDet(base))

proc fnvMix64*(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc fnvMixF64*(hIn: uint64, val: float64): uint64 {.inline.} =
  let q = int64(clampDet(val, -1e6, 1e6) * 1048576.0)
  fnvMix64(hIn, cast[uint64](q))
