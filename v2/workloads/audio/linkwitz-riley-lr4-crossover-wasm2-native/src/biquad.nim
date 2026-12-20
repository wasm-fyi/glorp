{.push checks: off.}

const PI* = 3.14159265358979323846'f64

proc cSin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cCos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cFabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

type
  Biquad* = object
    b0*, b1*, b2*: float64
    a1*, a2*: float64
    z1*, z2*: float64

  Lr4Crossover3Way* = object
    # Stage 1: f_low split into L1 and H1 via cascaded Butterworth pair
    low1A*, low1B*: Biquad
    high1A*, high1B*: Biquad
    # Stage 2: H1 split into Mid and High at f_high
    midA*, midB*: Biquad
    high2A*, high2B*: Biquad
    # All-pass phase compensation on L1 at f_high so Low + Mid + High has flat magnitude
    lowAllPass*: Biquad

proc reset*(b: var Biquad) {.inline.} =
  b.z1 = 0.0
  b.z2 = 0.0

proc process*(b: var Biquad, x: float64): float64 {.inline.} =
  # Transposed Direct Form II
  let y = b.b0 * x + b.z1
  b.z1 = b.b1 * x - b.a1 * y + b.z2
  b.z2 = b.b2 * x - b.a2 * y
  y

proc initButterworthLowpass*(b: var Biquad, fc, fs: float64) =
  let w0 = 2.0 * PI * fc / fs
  let cw = cCos(w0)
  let sw = cSin(w0)
  let q = 0.7071067811865475 # 1 / sqrt(2)
  let alpha = sw / (2.0 * q)
  let invA0 = 1.0 / (1.0 + alpha)
  let omc = 1.0 - cw
  b.b0 = (omc * 0.5) * invA0
  b.b1 = omc * invA0
  b.b2 = b.b0
  b.a1 = (-2.0 * cw) * invA0
  b.a2 = (1.0 - alpha) * invA0
  b.z1 = 0.0
  b.z2 = 0.0

proc initButterworthHighpass*(b: var Biquad, fc, fs: float64) =
  let w0 = 2.0 * PI * fc / fs
  let cw = cCos(w0)
  let sw = cSin(w0)
  let q = 0.7071067811865475
  let alpha = sw / (2.0 * q)
  let invA0 = 1.0 / (1.0 + alpha)
  let opc = 1.0 + cw
  b.b0 = (opc * 0.5) * invA0
  b.b1 = -opc * invA0
  b.b2 = b.b0
  b.a1 = (-2.0 * cw) * invA0
  b.a2 = (1.0 - alpha) * invA0
  b.z1 = 0.0
  b.z2 = 0.0

proc initAllpass2nd*(b: var Biquad, fc, fs: float64) =
  # 2nd-order all-pass matching the phase of LR4 (H_lp4 + H_hp4) at fc:
  # Q = 1 / sqrt(2), H_ap(z) = (a2 + a1 z^-1 + z^-2) / (1 + a1 z^-1 + a2 z^-2)
  let w0 = 2.0 * PI * fc / fs
  let cw = cCos(w0)
  let sw = cSin(w0)
  let q = 0.7071067811865475
  let alpha = sw / (2.0 * q)
  let invA0 = 1.0 / (1.0 + alpha)
  b.b0 = (1.0 - alpha) * invA0
  b.b1 = (-2.0 * cw) * invA0
  b.b2 = 1.0
  b.a1 = b.b1
  b.a2 = b.b0
  b.z1 = 0.0
  b.z2 = 0.0

proc init*(xover: var Lr4Crossover3Way, fLow, fHigh, fs: float64) =
  initButterworthLowpass(xover.low1A, fLow, fs)
  initButterworthLowpass(xover.low1B, fLow, fs)
  initButterworthHighpass(xover.high1A, fLow, fs)
  initButterworthHighpass(xover.high1B, fLow, fs)

  initButterworthLowpass(xover.midA, fHigh, fs)
  initButterworthLowpass(xover.midB, fHigh, fs)
  initButterworthHighpass(xover.high2A, fHigh, fs)
  initButterworthHighpass(xover.high2B, fHigh, fs)

  initAllpass2nd(xover.lowAllPass, fHigh, fs)

proc resetState*(xover: var Lr4Crossover3Way) =
  reset(xover.low1A)
  reset(xover.low1B)
  reset(xover.high1A)
  reset(xover.high1B)
  reset(xover.midA)
  reset(xover.midB)
  reset(xover.high2A)
  reset(xover.high2B)
  reset(xover.lowAllPass)

proc split*(xover: var Lr4Crossover3Way, x: float64): tuple[low, mid, high: float64] {.inline.} =
  # Note: Cascaded HP4 at fLow has zero-phase difference relative to LP4,
  # and H_lp4 + H_hp4 sums constructively (same sign) to an all-pass at fLow!
  let l1 = process(xover.low1B, process(xover.low1A, x))
  let h1 = process(xover.high1B, process(xover.high1A, x))
  let lowBand = process(xover.lowAllPass, l1)
  let midBand = process(xover.midB, process(xover.midA, h1))
  let highBand = process(xover.high2B, process(xover.high2A, h1))
  (lowBand, midBand, highBand)
