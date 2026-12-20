# Deterministic freestanding IEEE-754 math and FNV-1a hashing for Wasm 1.0 MVP.

const
  PI* = 3.14159265358979323846'f64
  TWO_PI* = 6.28318530717958647692'f64
  HALF_PI* = 1.57079632679489661923'f64
  LN2* = 0.693147180559945309417'f64
  INV_LN2* = 1.44269504088896340736'f64
  FNV_OFFSET* = 14695981039346656037'u64
  FNV_PRIME* = 1099511628211'u64

proc detFabs*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc detMin*(a, b: float64): float64 {.inline.} =
  if a < b: a else: b

proc detMax*(a, b: float64): float64 {.inline.} =
  if a > b: a else: b

proc detSqrt*(x: float64): float64 {.inline.} =
  if x <= 0.0:
    return 0.0
  # Hardware-accurate Newton-Raphson seeded via IEEE-754 exponent halving
  var bits = cast[uint64](x)
  let expBits = int64((bits shr 52) and 0x7FF'u64) - 1023
  let halfExp = (expBits shr 1) + 1023
  var y = cast[float64]((uint64(halfExp) shl 52) or (bits and 0x000FFFFFFFFFFFFF'u64))
  for _ in 0..5:
    y = 0.5 * (y + x / y)
  result = y

# Deterministic range-reduced exp(x) accurate to < 1e-14 on [-80, 80]
proc detExp*(x: float64): float64 =
  if x > 80.0:
    return 5.54062238439351e34
  if x < -80.0:
    return 0.0
  let kf = x * INV_LN2
  let k = if kf >= 0.0: int(kf + 0.5) else: int(kf - 0.5)
  let r = x - float64(k) * LN2
  # 11-term Horner Taylor polynomial on [-ln2/2, ln2/2]
  var p = 1.0 / 39916800.0
  p = p * r + 1.0 / 3628800.0
  p = p * r + 1.0 / 362880.0
  p = p * r + 1.0 / 40320.0
  p = p * r + 1.0 / 5040.0
  p = p * r + 1.0 / 720.0
  p = p * r + 1.0 / 120.0
  p = p * r + 1.0 / 24.0
  p = p * r + 1.0 / 6.0
  p = p * r + 0.5
  p = p * r + 1.0
  p = p * r + 1.0
  # Scale by 2^k via IEEE-754 exponent construction
  let pow2k = cast[float64](uint64(k + 1023) shl 52)
  result = p * pow2k

# Deterministic ln(x) for x > 0 accurate to < 1e-14
proc detLn*(x: float64): float64 =
  if x <= 0.0:
    return -80.0
  let bits = cast[uint64](x)
  let e = int((bits shr 52) and 0x7FF'u64) - 1023
  let mBits = (bits and 0x000FFFFFFFFFFFFF'u64) or (1023'u64 shl 52)
  var m = cast[float64](mBits) # m in [1, 2)
  var ee = e
  if m > 1.4142135623730951:
    m *= 0.5
    inc ee
  let t = (m - 1.0) / (m + 1.0)
  let t2 = t * t
  let poly = 1.0 + t2 * (1.0/3.0 + t2 * (1.0/5.0 + t2 * (1.0/7.0 + t2 * (1.0/9.0 + t2 * (1.0/11.0 + t2 * (1.0/13.0))))))
  result = float64(ee) * LN2 + 2.0 * t * poly

proc detSin*(x: float64): float64 =
  let kf = x / TWO_PI
  let k = if kf >= 0.0: int64(kf + 0.5) else: int64(kf - 0.5)
  var r = x - float64(k) * TWO_PI
  if r > PI: r -= TWO_PI
  if r < -PI: r += TWO_PI
  if r > HALF_PI:
    r = PI - r
  elif r < -HALF_PI:
    r = -PI - r
  let r2 = r * r
  let poly = 1.0 + r2 * (-1.0/6.0 + r2 * (1.0/120.0 + r2 * (-1.0/5040.0 +
    r2 * (1.0/362880.0 + r2 * (-1.0/39916800.0 + r2 * (1.0/6227020800.0))))))
  result = r * poly

proc fnvMixU64*(h: uint64, val: uint64): uint64 {.inline.} =
  var res = h
  var v = val
  for _ in 0..7:
    res = (res xor (v and 0xFF'u64)) * FNV_PRIME
    v = v shr 8
  result = res

proc fnvMixFloat*(h: uint64, x: float64): uint64 {.inline.} =
  let clean = if x == 0.0: 0.0 else: x
  let q = if clean >= 0.0: int64(clean * 1e7 + 0.5) else: int64(clean * 1e7 - 0.5)
  var res = fnvMixU64(h, cast[uint64](q))
  res = fnvMixU64(res, cast[uint64](clean))
  result = res
