{.push checks: off.}

proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_exp(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_log(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc c_pow(x, y: float64): float64 {.importc: "pow", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

const
  PI* = 3.14159265358979323846'f64
  LN10* = 2.30258509299404568402'f64
  RMS_WIN_MAX* = 512

template sin64*(x: float64): float64 = c_sin(x)
template cos64*(x: float64): float64 = c_cos(x)
template exp64*(x: float64): float64 = c_exp(x)
template log10_64*(x: float64): float64 = c_log(x) / LN10
template pow64*(x, y: float64): float64 = c_pow(x, y)
template sqrt64*(x: float64): float64 = c_sqrt(x)
template fabs64*(x: float64): float64 = c_fabs(x)

type
  CompressorConfig* = object
    sampleRate*: float64
    thresholdDb*: float64   # e.g. -18.0 dBFS
    ratio*: float64         # e.g. 4.0 (4:1)
    kneeWidthDb*: float64   # e.g. 6.0 dB soft knee
    attackMs*: float64      # e.g. 5.0 ms
    releaseMs*: float64     # e.g. 80.0 ms
    makeupDb*: float64      # e.g. 4.5 dB
    windowLen*: int

  RmsCompressor* = object
    winBuf: array[RMS_WIN_MAX, float64]
    winIdx: int
    winLen: int
    invWinLen: float64
    sumSq: float64
    sampleCount: int
    envGainDb: float64      # smoothed gain reduction in dB (<= 0)
    alphaAtk: float64
    alphaRel: float64
    thresholdDb: float64
    ratio: float64
    kneeWidthDb: float64
    makeupDb: float64

proc initCompressor*(c: var RmsCompressor; cfg: CompressorConfig) =
  var w = cfg.windowLen
  if w < 16: w = 16
  if w > RMS_WIN_MAX: w = RMS_WIN_MAX
  c.winLen = w
  c.invWinLen = 1.0 / float64(w)
  c.winIdx = 0
  c.sumSq = 0.0
  c.sampleCount = 0
  c.envGainDb = 0.0
  for i in 0 ..< RMS_WIN_MAX:
    c.winBuf[i] = 0.0

  let atkSamples = (cfg.attackMs * 0.001) * cfg.sampleRate
  let relSamples = (cfg.releaseMs * 0.001) * cfg.sampleRate
  c.alphaAtk = if atkSamples > 0.5: exp64(-1.0 / atkSamples) else: 0.0
  c.alphaRel = if relSamples > 0.5: exp64(-1.0 / relSamples) else: 0.0
  c.thresholdDb = cfg.thresholdDb
  c.ratio = if cfg.ratio < 1.0: 1.0 else: cfg.ratio
  c.kneeWidthDb = if cfg.kneeWidthDb < 0.0: 0.0 else: cfg.kneeWidthDb
  c.makeupDb = cfg.makeupDb

proc computeSoftKneeGainDb*(c: RmsCompressor; inputDb: float64): float64 {.inline.} =
  ## Log-domain soft-knee static transfer curve returning gain reduction in dB (<= 0).
  let slope = (1.0 / c.ratio) - 1.0
  let halfW = 0.5 * c.kneeWidthDb
  let diff = inputDb - c.thresholdDb
  if c.kneeWidthDb > 0.0 and diff > -halfW and diff < halfW:
    let x = diff + halfW
    result = slope * (x * x) / (2.0 * c.kneeWidthDb)
  elif diff >= halfW:
    result = slope * diff
  else:
    result = 0.0

proc processSample*(c: var RmsCompressor; xL, xR: float64; outL, outR: var float64): float64 =
  ## Linked-stereo feedforward RMS compressor: detects max/average stereo power,
  ## updates sliding RMS window, computes soft-knee target dB, and smooths with
  ## decoupled attack/release ballistics. Returns applied gain reduction (dB).
  let instPow = 0.5 * (xL * xL + xR * xR)
  let oldPow = c.winBuf[c.winIdx]
  c.winBuf[c.winIdx] = instPow
  c.sumSq += instPow - oldPow
  c.winIdx += 1
  if c.winIdx >= c.winLen:
    c.winIdx = 0

  # Periodic exact re-summation eliminates floating-point drift in sliding window
  c.sampleCount += 1
  if (c.sampleCount and 255) == 0:
    var acc = 0.0
    for i in 0 ..< c.winLen:
      acc += c.winBuf[i]
    c.sumSq = acc

  var meanSq = c.sumSq * c.invWinLen
  if meanSq < 1e-12:
    meanSq = 1e-12
  let rmsDb = 10.0 * log10_64(meanSq)
  let targetGrDb = computeSoftKneeGainDb(c, rmsDb)

  # Attack when gain reduction is deepening (targetGrDb < envGainDb), else release
  if targetGrDb < c.envGainDb:
    c.envGainDb = c.alphaAtk * c.envGainDb + (1.0 - c.alphaAtk) * targetGrDb
  else:
    c.envGainDb = c.alphaRel * c.envGainDb + (1.0 - c.alphaRel) * targetGrDb

  let totalGainDb = c.envGainDb + c.makeupDb
  let linGain = pow64(10.0, totalGainDb * 0.05)
  outL = xL * linGain
  outR = xR * linGain
  result = c.envGainDb

{.pop.}
