{.push checks: off.}

import ringbuf
import indicators

const
  NUM_BARS = 2048

var
  gBars: array[NUM_BARS, OhlcvBar]

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc quantize8(v: float64): uint64 {.inline.} =
  var s = v * 1e6
  if s > 9e17: s = 9e17
  elif s < -9e17: s = -9e17
  let r = if s >= 0.0: s + 0.5 else: s - 0.5
  cast[uint64](int64(r))

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc verifyWelfordAndDeque(): bool =
  # Verify Welford sliding variance matches exact two-pass variance on 200 synthetic points
  var w: WelfordWindow
  initWelford(w, 20)
  var hh: MonoExtremeQueue
  var ll: MonoExtremeQueue
  initMonoQueue(hh, 9, true)
  initMonoQueue(ll, 9, false)

  var seqVals: array[200, float64]
  var rng = 0x123456789ABCDEF0'u64
  for i in 0 ..< 200:
    let u = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0
    let x = 100.0 + 12.0 * sin64(float64(i) * 0.17) + 3.5 * (u - 0.5)
    seqVals[i] = x
    pushWelford(w, x)
    let qMax = pushMonoQueue(hh, int32(i), x)
    let qMin = pushMonoQueue(ll, int32(i), x)

    if i >= 19:
      # Two-pass reference mean & variance over last 20 elements
      var sum = 0.0
      for k in (i - 19) .. i:
        sum += seqVals[k]
      let refMean = sum / 20.0
      var ssq = 0.0
      for k in (i - 19) .. i:
        let d = seqVals[k] - refMean
        ssq += d * d
      let refVar = ssq / 20.0
      if fabs64(w.mean - refMean) > 1e-10 or fabs64(varianceWelford(w) - refVar) > 1e-9:
        return false

    if i >= 8:
      var rMax = seqVals[i]
      var rMin = seqVals[i]
      for k in (i - 8) .. i:
        if seqVals[k] > rMax: rMax = seqVals[k]
        if seqVals[k] < rMin: rMin = seqVals[k]
      if fabs64(qMax - rMax) > 1e-12 or fabs64(qMin - rMin) > 1e-12:
        return false

  true

proc synthesizeOhlcvStream(seed: uint64, volRegime: float64, trendSlope: float64) =
  var rng = seed
  var price = 420.0
  for i in 0 ..< NUM_BARS:
    let r1 = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
    let r2 = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0
    let r3 = float64(splitmix64(rng) and 0xFFFF'u64) / 65535.0

    # Volatility clustering: squeeze periods alternating with expansion bursts
    let cyc = 0.5 + 0.5 * cos64(float64(i) * 0.025)
    let barVol = volRegime * (0.4 + 1.4 * cyc)
    let wave = 0.35 * sin64(float64(i) * 0.045)
    let openP = price
    let closeP = openP * (1.0 + trendSlope + 0.004 * wave + barVol * 0.018 * r1)
    let bodyHi = if openP > closeP: openP else: closeP
    let bodyLo = if openP < closeP: openP else: closeP
    let highP = bodyHi * (1.0 + barVol * 0.008 * r2)
    let lowP = bodyLo * (1.0 - barVol * 0.008 * r3)
    let vol = 100000.0 * (1.0 + 2.5 * cyc + fabs64(r1) * 4.0)

    gBars[i] = OhlcvBar(open: openP, high: highP, low: lowP, close: closeP, volume: vol)
    price = if closeP > 10.0: closeP else: 10.0

proc benchmark*(): uint64 {.exportc.} =
  if not verifyWelfordAndDeque():
    return 0xDEAD000100000001'u64

  var checksum = 0xcbf29ce484222325'u64
  var eng: IndicatorEngine

  let bbPeriods = [20'i32, 20'i32, 50'i32]
  let bbMults   = [2.0'f64, 2.5'f64, 2.0'f64]
  let seeds     = [0xA101_B202_C303_D404'u64, 0xE505_F606_1707_2808'u64, 0x3909_4A0A_5B0B_6C0C'u64]
  let vols      = [1.0'f64, 1.85'f64, 0.75'f64]
  let trends    = [0.00035'f64, -0.00025'f64, 0.00010'f64]

  for reg in 0 ..< 3:
    synthesizeOhlcvStream(seeds[reg], vols[reg], trends[reg])
    initIndicatorEngine(eng, bbPeriods[reg], bbMults[reg])

    var pnl = 0.0
    var pos: int32 = 0
    for i in 0 ..< NUM_BARS:
      let snap = stepIndicator(eng, gBars[i])
      if i > 0 and pos != 0:
        pnl += float64(pos) * (gBars[i].close - gBars[i - 1].close)

      if snap.signalScore >= 2:
        pos = 1
      elif snap.signalScore <= -2:
        pos = -1
      elif snap.signalScore == 0:
        pos = 0

      if (i and 7) == 0 and i >= 52:
        checksum = mix64(checksum, quantize8(snap.bbUpper))
        checksum = mix64(checksum, quantize8(snap.bbMiddle))
        checksum = mix64(checksum, quantize8(snap.bbLower))
        checksum = mix64(checksum, quantize8(snap.bbPercentB))
        checksum = mix64(checksum, quantize8(snap.tenkanSen))
        checksum = mix64(checksum, quantize8(snap.kijunSen))
        checksum = mix64(checksum, quantize8(snap.senkouSpanA))
        checksum = mix64(checksum, quantize8(snap.senkouSpanB))
        checksum = mix64(checksum, cast[uint64](int64(snap.signalScore)))

    checksum = mix64(checksum, quantize8(pnl))
    checksum = mix64(checksum, uint64(eng.squeezeCount))
    checksum = mix64(checksum, uint64(eng.bullBreakouts))
    checksum = mix64(checksum, uint64(eng.bearBreakouts))

  checksum

{.pop.}
