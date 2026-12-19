{.push checks: off.}

proc glorp_heap_reset*() {.importc.}
proc c_sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_pow*(x, y: float64): float64 {.importc: "pow", header: "<math.h>".}

proc absDet*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc maxDet*(a, b: float64): float64 {.inline.} =
  if a >= b: a else: b

proc minDet*(a, b: float64): float64 {.inline.} =
  if a <= b: a else: b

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

proc fnvMixU64*(hIn, v: uint64): uint64 {.inline.} =
  var h = hIn xor v
  h = h * 0x100000001b3'u64
  h = h xor (h shr 33)
  h = h * 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc fnvMixF64*(hIn: uint64, x: float64): uint64 {.inline.} =
  # Quantize at 1e9 so tiny cross-arch rounding is preserved reproducibly on IEEE-754
  let scaled = x * 1e9
  let q = int64(scaled + (if scaled >= 0.0: 0.5 else: -0.5))
  fnvMixU64(hIn, cast[uint64](q))
