import math_det

const
  OversampleFactor* = 4
  TapsPerPhase* = 12
  TotalTaps* = OversampleFactor * TapsPerPhase # 48-tap 4x polyphase FIR bank

{.compile: "polyphase_simd.c".}
proc polyphase4x_true_peak_simd(
  samples: ptr float32,
  len: int32,
  coeffs_4x12: ptr float32,
  delay_12: ptr float32,
  clip_thresh: float32,
  clip_count_out: ptr uint32,
  acc_hash: ptr uint64
): float32 {.importc, header: "polyphase_simd.h".}

type
  TruePeakMeter* = object
    coeffs*: array[TapsPerPhase * OversampleFactor, float32]
    delay*: array[4, array[TapsPerPhase, float32]]
    truePeakLin*: array[4, float32]
    samplePeakLin*: array[4, float32]
    clipCount*: array[4, uint32]

proc initMeter*(m: var TruePeakMeter) =
  # Build 48-tap (4-phase x 12-tap) Kaiser-windowed sinc 4x interpolation filter
  # matching ITU-R BS.1770-4 oversampling filter architecture.
  # Cutoff at 0.115 * 4x_rate (0.92 * 1x_Nyquist), Kaiser beta = 6.8 (>70 dB stopband).
  const
    Fc = 0.115'f64
    Beta = 6.8'f64
    HalfSpan = (float64(TotalTaps) - 1.0) * 0.5 # 23.5
  let i0Beta = besselI0(Beta)
  var proto: array[TotalTaps, float64]

  for n in 0..<TotalTaps:
    let x = float64(n) - HalfSpan
    let sincVal =
      if (if x < 0.0: -x else: x) < 1e-9:
        2.0 * Fc
      else:
        sinD(TwoPiD * Fc * x) / (PiD * x)
    let r = x / HalfSpan
    let arg = 1.0 - r * r
    let win = if arg > 0.0: besselI0(Beta * sqrtD(arg)) / i0Beta else: 0.0
    proto[n] = sincVal * win * float64(OversampleFactor)

  # Normalize each of the 4 polyphase sub-filters to exact unity DC gain
  # and store transposed as [k * 4 + phase] for 4-lane SIMD128 evaluation.
  for p in 0..<OversampleFactor:
    var sumP = 0.0
    for k in 0..<TapsPerPhase:
      sumP += proto[k * OversampleFactor + p]
    let invSum = 1.0 / sumP
    for k in 0..<TapsPerPhase:
      m.coeffs[k * OversampleFactor + p] = float32(proto[k * OversampleFactor + p] * invSum)

  for ch in 0..<4:
    m.truePeakLin[ch] = 0.0'f32
    m.samplePeakLin[ch] = 0.0'f32
    m.clipCount[ch] = 0'u32
    for k in 0..<TapsPerPhase:
      m.delay[ch][k] = 0.0'f32

proc processChannel*(
  m: var TruePeakMeter,
  ch: int,
  samples: ptr float32,
  nSamples: int32,
  clipThresh: float32,
  accHash: var uint64
) =
  let sArr = cast[ptr UncheckedArray[float32]](samples)
  var sPeak = 0.0'f32
  for i in 0..<int(nSamples):
    let v = sArr[i]
    let av = if v < 0.0'f32: -v else: v
    if av > sPeak: sPeak = av

  var clips: uint32 = 0
  let tp = polyphase4x_true_peak_simd(
    samples,
    nSamples,
    addr m.coeffs[0],
    addr m.delay[ch][0],
    clipThresh,
    addr clips,
    addr accHash
  )
  m.samplePeakLin[ch] = sPeak
  if tp > m.truePeakLin[ch]:
    m.truePeakLin[ch] = tp
  m.clipCount[ch] += clips
