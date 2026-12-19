{.push checks: off.}

proc glorp_heap_reset*() {.importc.}
proc cExp*(x: float64): float64 {.importc: "exp".}
proc cLog*(x: float64): float64 {.importc: "log".}
proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cCos*(x: float64): float64 {.importc: "cos".}

const TwoPi* = 6.28318530717958647692

proc splitmix64*(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc nextUniform*(state: var uint64): float64 =
  let u = splitmix64(state) shr 11
  result = (float64(u) + 0.5) * (1.0 / 9007199254740992.0)

proc nextNormal*(state: var uint64): float64 =
  var u1 = nextUniform(state)
  if u1 < 1e-12: u1 = 1e-12
  let u2 = nextUniform(state)
  result = cSqrt(-2.0 * cLog(u1)) * cCos(TwoPi * u2)

proc fnvMixU64*(h, v: uint64): uint64 =
  result = (h xor v) * 0x100000001b3'u64

proc fnvMixF64*(h: uint64, v: float64, scale: float64 = 1e5): uint64 =
  var c = v
  if c > 1e9: c = 1e9
  elif c < -1e9: c = -1e9
  let q = int64(c * scale + (if c >= 0.0: 0.5 else: -0.5))
  result = fnvMixU64(h, cast[uint64](q))
