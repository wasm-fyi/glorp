const
  SAMPLE_RATE* = 16000
  FRAME_LEN* = 320        # 20ms @ 16 kHz
  SUBFR_LEN* = 80         # 5ms subframe (4 per frame)
  NUM_SUBFR* = 4
  LPC_ORDER* = 16
  LTP_TAPS* = 5
  MIN_PITCH_LAG* = 32     # 500 Hz
  MAX_PITCH_LAG* = 288    # ~55 Hz
  HIST_LEN* = 320         # > MAX_PITCH_LAG + LTP_TAPS
  LSF_STAGE0_N* = 32
  LSF_STAGE1_N* = 16
  LTP_CB_N* = 16
  NUM_FRAMES* = 24
  PI_F32* = 3.141592653589793'f32

proc c_cosf*(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc c_sinf*(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc c_sqrtf*(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc c_fabsf*(x: float32): float32 {.importc: "fabsf", header: "<math.h>".}
proc c_logf*(x: float32): float32 {.importc: "logf", header: "<math.h>".}
proc c_log10f*(x: float32): float32 {.inline.} = c_logf(x) * 0.4342944819032518'f32

var
  gSineWindow*: array[FRAME_LEN, float32]
  gLsfMean*: array[LPC_ORDER, float32]
  gLsfStage0*: array[LSF_STAGE0_N, array[LPC_ORDER, float32]]
  gLsfStage1*: array[LSF_STAGE1_N, array[LPC_ORDER, float32]]
  gLtpCodebook*: array[LTP_CB_N, array[LTP_TAPS, float32]]
  gPerceptGamma1*: array[LPC_ORDER, float32]
  gPerceptGamma2*: array[LPC_ORDER, float32]

proc initTables*() =
  # Half-sine asymmetric-friendly analysis window
  for n in 0 ..< FRAME_LEN:
    gSineWindow[n] = c_sinf(PI_F32 * (float32(n) + 0.5'f32) / float32(FRAME_LEN))

  # Uniformly spaced speech spectral mean LSF vector + formant biases
  for k in 0 ..< LPC_ORDER:
    let base = (float32(k + 1) / float32(LPC_ORDER + 1)) * PI_F32
    gLsfMean[k] = base

  # Bandwidth expansion perceptual weighting factors gamma1=0.92, gamma2=0.65
  var g1 = 0.92'f32
  var g2 = 0.65'f32
  for k in 0 ..< LPC_ORDER:
    gPerceptGamma1[k] = g1
    gPerceptGamma2[k] = g2
    g1 *= 0.92'f32
    g2 *= 0.65'f32

  # Multi-stage SILK LSF vector quantizer codebooks (32 coarse + 16 residual)
  for c in 0 ..< LSF_STAGE0_N:
    let tilt = (float32(c) - 15.5'f32) * 0.012'f32
    let formantShift = c_sinf(float32(c) * 0.62'f32) * 0.055'f32
    for k in 0 ..< LPC_ORDER:
      let harmonic = c_cosf(float32(k + 1) * (0.45'f32 + 0.07'f32 * float32(c and 7))) * 0.038'f32
      gLsfStage0[c][k] = tilt * float32(k + 1) * 0.14'f32 + formantShift + harmonic

  for c in 0 ..< LSF_STAGE1_N:
    for k in 0 ..< LPC_ORDER:
      let fine = c_sinf(float32((c + 1) * (k + 3)) * 0.71'f32) * 0.024'f32
      gLsfStage1[c][k] = fine

  # 16-entry SILK 5-tap M-LTP pitch predictor codebook (symmetric & asymmetric taps)
  for c in 0 ..< LTP_CB_N:
    let gain = 0.35'f32 + 0.035'f32 * float32(c)
    let phase = float32(c mod 5 - 2) * 0.11'f32
    var t0 = 0.06'f32 * gain - phase * 0.35'f32
    var t1 = 0.21'f32 * gain - phase * 0.15'f32
    var t2 = 0.46'f32 * gain
    var t3 = 0.21'f32 * gain + phase * 0.15'f32
    var t4 = 0.06'f32 * gain + phase * 0.35'f32
    let sum = t0 + t1 + t2 + t3 + t4
    if sum > 0.96'f32:
      let scale = 0.96'f32 / sum
      t0 *= scale
      t1 *= scale
      t2 *= scale
      t3 *= scale
      t4 *= scale
    gLtpCodebook[c][0] = t0
    gLtpCodebook[c][1] = t1
    gLtpCodebook[c][2] = t2
    gLtpCodebook[c][3] = t3
    gLtpCodebook[c][4] = t4
