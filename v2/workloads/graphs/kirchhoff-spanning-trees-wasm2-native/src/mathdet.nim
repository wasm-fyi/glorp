{.push checks: off.}

const
  Prime1* = 1_000_000_007'u64
  Prime2* = 998_244_353'u64
  Ln2* = 0.69314718055994530942
  Sqrt2* = 1.41421356237309504880

proc absDet*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc lnDet*(x: float64): float64 =
  if x <= 0.0:
    return -1e300
  let bits = cast[uint64](x)
  var exp = int64((bits shr 52) and 0x7FF'u64) - 1023
  let mantBits = (bits and 0x000F_FFFF_FFFF_FFFF'u64) or 0x3FF0_0000_0000_0000'u64
  var m = cast[float64](mantBits)
  if m > Sqrt2:
    m *= 0.5
    inc exp
  let u = (m - 1.0) / (m + 1.0)
  let u2 = u * u
  let poly = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 * (1.0 / 11.0 + u2 * (1.0 / 13.0)))))))
  float64(exp) * Ln2 + 2.0 * poly

proc modNorm*(x: int64, p: uint64): uint64 {.inline.} =
  let m = int64(p)
  var r = x mod m
  if r < 0: r += m
  uint64(r)

proc modPow*(baseIn, expIn, p: uint64): uint64 =
  var res = 1'u64
  var b = baseIn mod p
  var e = expIn
  while e > 0'u64:
    if (e and 1'u64) != 0'u64:
      res = (res * b) mod p
    b = (b * b) mod p
    e = e shr 1
  res

proc modInv*(a, p: uint64): uint64 {.inline.} =
  modPow(a, p - 2'u64, p)

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnvMixU64*(hIn, v: uint64): uint64 {.inline.} =
  var h = hIn xor v
  h = h * 0x100000001b3'u64
  h = h xor (h shr 33)
  h = h * 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc fnvMixF64*(hIn: uint64, x: float64): uint64 {.inline.} =
  let scaled = x * 1e6
  let q = int64(scaled + (if scaled >= 0.0: 0.5 else: -0.5))
  fnvMixU64(hIn, cast[uint64](q))
