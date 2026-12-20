{.push checks: off.}

const
  PI_F32* = 3.14159265358979323846'f32
  TAU_F32* = 6.28318530717958647692'f32

proc sinf*(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc atan2f*(y, x: float32): float32 {.importc: "atan2f", header: "<math.h>".}
proc sqrtf*(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc: "fabsf", header: "<math.h>".}
proc floorf*(x: float32): float32 {.importc: "floorf", header: "<math.h>".}
proc expf*(x: float32): float32 {.importc: "expf", header: "<math.h>".}

proc atan2Approx*(y, x: float32): float32 {.inline.} =
  # Deterministic atan2 using glorp_math_fmt's atan2 double precision
  proc c_atan2(yy, xx: float64): float64 {.importc: "atan2", header: "<math.h>".}
  float32(c_atan2(float64(y), float64(x)))

proc princarg*(phase: float32): float32 {.inline.} =
  ## Wrap phase angle into [-pi, pi].
  let k = floorf((phase + PI_F32) / TAU_F32)
  phase - k * TAU_F32

proc cubicCatmullRom*(y0, y1, y2, y3, t: float32): float32 {.inline.} =
  let a0 = -0.5'f32 * y0 + 1.5'f32 * y1 - 1.5'f32 * y2 + 0.5'f32 * y3
  let a1 = y0 - 2.5'f32 * y1 + 2.0'f32 * y2 - 0.5'f32 * y3
  let a2 = -0.5'f32 * y0 + 0.5'f32 * y2
  let a3 = y1
  ((a0 * t + a1) * t + a2) * t + a3

proc simdApplyWindow*(inPcm, win, outRe, outIm: ptr float32, n: int32) {.importc: "simd_apply_window", cdecl.}
proc simdOverlapAdd*(dst, normAcc, frameRe, win: ptr float32, n: int32) {.importc: "simd_overlap_add", cdecl.}
proc simdQuantizeSatI16*(inPcm: ptr float32, outI16: ptr int16, n: int32) {.importc: "simd_quantize_sat_i16", cdecl.}
