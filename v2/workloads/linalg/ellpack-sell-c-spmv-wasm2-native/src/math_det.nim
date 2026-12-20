{.push checks: off.}

proc absDet*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc sqrtDet*(x: float64): float64 {.inline.} =
  if x <= 0.0: return 0.0
  let bits = cast[uint64](x)
  let guess = (bits shr 1) + 0x1ff8000000000000'u64
  var y = cast[float64](guess)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y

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
  let scaled = x * 1e7
  let q = int64(scaled + (if scaled >= 0.0: 0.5 else: -0.5))
  fnvMixU64(hIn, cast[uint64](q))
