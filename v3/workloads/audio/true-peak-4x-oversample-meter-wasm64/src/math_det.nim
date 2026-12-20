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

proc sqrtD*(x: float64): float64 =
  if x <= 0.0: return 0.0
  var g = if x > 1.0: x * 0.5 else: 1.0
  for _ in 0..9:
    g = 0.5 * (g + x / g)
  return g

proc besselI0*(x: float64): float64 =
  let ax = if x < 0.0: -x else: x
  let half = 0.5 * ax
  let h2 = half * half
  var sum = 1.0
  var term = 1.0
  for k in 1..18:
    term *= h2 / float64(k * k)
    sum += term
  return sum

proc lnD*(x: float64): float64 =
  if x <= 0.0: return -1e9
  var m = x
  var e = 0
  while m >= 1.0:
    m *= 0.5
    inc e
  while m < 0.5:
    m *= 2.0
    dec e
  if m < 0.7071067811865476:
    m *= 2.0
    dec e
  let t = (m - 1.0) / (m + 1.0)
  let t2 = t * t
  var term = t
  var sum = t
  for k in 1..14:
    term *= t2
    sum += term / float64(2 * k + 1)
  const Ln2 = 0.69314718055994530942'f64
  return 2.0 * sum + float64(e) * Ln2

proc dbFromLinear*(amp: float64): float64 =
  if amp <= 1e-12: return -120.0
  const Ln10 = 2.30258509299404568402'f64
  return 20.0 * (lnD(amp) / Ln10)
