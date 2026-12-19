const PiD* = 3.14159265358979323846'f64
const TwoPiD* = 6.28318530717958647692'f64

proc sinD*(xIn: float64): float64 =
  var x = xIn
  let k = int64(x / TwoPiD)
  x -= float64(k) * TwoPiD
  if x > PiD: x -= TwoPiD
  if x < -PiD: x += TwoPiD
  if x > PiD * 0.5: x = PiD - x
  elif x < -PiD * 0.5: x = -PiD - x
  let x2 = x * x
  var term = x
  var sum = x
  for i in 1..9:
    term *= -x2 / float64((2 * i) * (2 * i + 1))
    sum += term
  return sum

proc cosD*(x: float64): float64 {.inline.} =
  sinD(x + PiD * 0.5)

proc sqrtF*(x: float32): float32 {.inline.} =
  if x <= 0.0'f32: return 0.0'f32
  var g = if x > 1.0'f32: x * 0.5'f32 else: 1.0'f32
  for _ in 0..7:
    g = 0.5'f32 * (g + x / g)
  return g

proc quadraticWeights*(fx: float32, w: var array[3, float32]) {.inline.} =
  # Quadratic B-spline weights for fx in [0.5, 1.5] around center node 1
  let d0 = 1.5'f32 - fx
  let d1 = fx - 1.0'f32
  let d2 = fx - 0.5'f32
  w[0] = 0.5'f32 * d0 * d0
  w[1] = 0.75'f32 - d1 * d1
  w[2] = 0.5'f32 * d2 * d2
