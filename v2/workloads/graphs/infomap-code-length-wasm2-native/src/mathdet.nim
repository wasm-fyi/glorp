{.push checks: off.}

const
  InvLn2* = 1.44269504088896340736
  Sqrt2* = 1.41421356237309504880
  InvSqrt2* = 0.70710678118654752440

proc absDet*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc log2Det*(x: float64): float64 =
  ## Deterministic IEEE-754 binary64 log2(x) for x > 0.
  if x <= 0.0:
    return -1e300
  var bits = cast[uint64](x)
  var exp = int64((bits shr 52) and 0x7FF'u64) - 1023
  # Normalize mantissa to [1.0, 2.0)
  let mantBits = (bits and 0x000F_FFFF_FFFF_FFFF'u64) or 0x3FF0_0000_0000_0000'u64
  var m = cast[float64](mantBits)
  if m > Sqrt2:
    m *= 0.5
    inc exp
  # Range-reduced u = (m - 1) / (m + 1) in [-0.17157, 0.17157]
  let u = (m - 1.0) / (m + 1.0)
  let u2 = u * u
  let poly = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 * (1.0 / 11.0 + u2 * (1.0 / 13.0)))))))
  float64(exp) + 2.0 * poly * InvLn2

proc plogp*(x: float64): float64 {.inline.} =
  if x <= 1e-18:
    0.0
  else:
    x * log2Det(x)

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
  let scaled = x * 1e8
  let q = int64(scaled + (if scaled >= 0.0: 0.5 else: -0.5))
  fnvMixU64(hIn, cast[uint64](q))
