{.push checks: off.}

import compressor

const
  SAMPLE_RATE = 48000.0'f64
  FRAMES = 6144

var
  inL: array[FRAMES, float64]
  inR: array[FRAMES, float64]

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc quantize(vIn: float64): uint64 {.inline.} =
  var v = vIn
  if v > 2.0: v = 2.0
  elif v < -2.0: v = -2.0
  let scaled = v * 4194303.0
  let rounded = if scaled >= 0.0: scaled + 0.5 else: scaled - 0.5
  let q = int64(rounded)
  cast[uint64](q)

proc verifyCurve(): bool =
  var c: RmsCompressor
  initCompressor(c, CompressorConfig(
    sampleRate: SAMPLE_RATE,
    thresholdDb: -18.0,
    ratio: 4.0,
    kneeWidthDb: 6.0,
    attackMs: 4.0,
    releaseMs: 60.0,
    makeupDb: 0.0,
    windowLen: 256
  ))
  # Below knee (-24 dB < -21 dB): 0 dB reduction
  if fabs64(computeSoftKneeGainDb(c, -24.0)) > 1e-9:
    return false
  # Exactly at threshold (-18 dB) inside 6 dB knee: (1/4 - 1) * 3^2 / 12 = -0.5625 dB
  if fabs64(computeSoftKneeGainDb(c, -18.0) - (-0.5625)) > 1e-6:
    return false
  # Above knee (-6 dB >= -15 dB): (1/4 - 1) * (-6 - (-18)) = -9.0 dB
  if fabs64(computeSoftKneeGainDb(c, -6.0) - (-9.0)) > 1e-6:
    return false
  true

proc synthesizeProgram() =
  for i in 0 ..< FRAMES:
    let t = float64(i) / SAMPLE_RATE
    # Dynamic envelope: quiet -> mid-level -> heavy transient burst -> decay tail
    var amp = 0.04
    if i >= 768 and i < 2048:
      amp = 0.22
    elif i >= 2048 and i < 3840:
      # Punchy 808/drum transient hits every 512 samples
      let phaseInHit = float64((i - 2048) and 511)
      amp = 0.20 + 0.78 * exp64(-phaseInHit / 140.0)
    elif i >= 3840:
      amp = 0.12 + 0.35 * exp64(-float64(i - 3840) / 900.0)

    let sigL = amp * (0.65 * sin64(2.0 * PI * 180.0 * t) + 0.35 * sin64(2.0 * PI * 540.0 * t + 0.3))
    let sigR = amp * (0.62 * sin64(2.0 * PI * 180.5 * t + 0.5) + 0.38 * cos64(2.0 * PI * 810.0 * t))
    inL[i] = sigL
    inR[i] = sigR

proc benchmark*(): uint64 {.exportc.} =
  if not verifyCurve():
    return 0xDEAD000300000001'u64

  synthesizeProgram()

  let configs = [
    CompressorConfig(
      sampleRate: SAMPLE_RATE, thresholdDb: -18.0, ratio: 4.0,
      kneeWidthDb: 6.0, attackMs: 5.0, releaseMs: 80.0, makeupDb: 3.5, windowLen: 256
    ),
    CompressorConfig(
      sampleRate: SAMPLE_RATE, thresholdDb: -12.0, ratio: 8.0,
      kneeWidthDb: 3.0, attackMs: 1.5, releaseMs: 45.0, makeupDb: 2.0, windowLen: 128
    ),
    CompressorConfig(
      sampleRate: SAMPLE_RATE, thresholdDb: -24.0, ratio: 2.5,
      kneeWidthDb: 10.0, attackMs: 12.0, releaseMs: 150.0, makeupDb: 5.0, windowLen: 512
    )
  ]

  var checksum = 0xcbf29ce484222325'u64
  var comp: RmsCompressor

  for cfgIdx in 0 ..< 3:
    initCompressor(comp, configs[cfgIdx])
    var minGrDb = 0.0
    var rmsInAcc = 0.0
    var rmsOutAcc = 0.0

    for i in 0 ..< FRAMES:
      var yL, yR: float64
      let gr = processSample(comp, inL[i], inR[i], yL, yR)
      if gr < minGrDb:
        minGrDb = gr
      rmsInAcc += inL[i] * inL[i] + inR[i] * inR[i]
      rmsOutAcc += yL * yL + yR * yR

      if (i and 7) == 0:
        checksum = mix64(checksum, quantize(yL))
        checksum = mix64(checksum, quantize(yR))

    # Must engage substantial gain reduction during burst section
    if minGrDb > -2.0:
      return 0xDEAD000300000002'u64 or uint64(cfgIdx)
    checksum = mix64(checksum, quantize(minGrDb))
    checksum = mix64(checksum, quantize(sqrt64(rmsOutAcc / rmsInAcc)))

  checksum

{.pop.}
