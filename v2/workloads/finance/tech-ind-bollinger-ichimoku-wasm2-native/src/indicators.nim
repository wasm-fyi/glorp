{.push checks: off.}

import ringbuf

const
  ICHIMOKU_DISPLACEMENT* = 26
  CLOUD_RING_LEN* = 32 # >= 27, power of 2
  PRICE_RING_LEN* = 32

type
  IndicatorSnapshot* = object
    bbUpper*: float64
    bbMiddle*: float64
    bbLower*: float64
    bbPercentB*: float64
    bbBandwidth*: float64
    tenkanSen*: float64
    kijunSen*: float64
    senkouSpanA*: float64 # Active cloud at current bar t (computed 26 bars ago)
    senkouSpanB*: float64
    chikouDiff*: float64  # Current close minus close[t - 26]
    signalScore*: int32   # -3 (strong bear) .. +3 (strong bull)

  IndicatorEngine* = object
    bbWin*: WelfordWindow
    bbStdMult*: float64
    hh9*: MonoExtremeQueue
    ll9*: MonoExtremeQueue
    hh26*: MonoExtremeQueue
    ll26*: MonoExtremeQueue
    hh52*: MonoExtremeQueue
    ll52*: MonoExtremeQueue
    spanARing*: array[CLOUD_RING_LEN, float64]
    spanBRing*: array[CLOUD_RING_LEN, float64]
    closeRing*: array[PRICE_RING_LEN, float64]
    barIdx*: int32
    prevTenkan*: float64
    prevKijun*: float64
    minBandwidth*: float64
    squeezeCount*: int32
    bullBreakouts*: int32
    bearBreakouts*: int32

proc initIndicatorEngine*(eng: var IndicatorEngine, bbPeriod: int32, bbMult: float64) =
  initWelford(eng.bbWin, bbPeriod)
  eng.bbStdMult = bbMult
  initMonoQueue(eng.hh9, 9, true)
  initMonoQueue(eng.ll9, 9, false)
  initMonoQueue(eng.hh26, 26, true)
  initMonoQueue(eng.ll26, 26, false)
  initMonoQueue(eng.hh52, 52, true)
  initMonoQueue(eng.ll52, 52, false)
  for i in 0 ..< CLOUD_RING_LEN:
    eng.spanARing[i] = 0.0
    eng.spanBRing[i] = 0.0
    eng.closeRing[i] = 0.0
  eng.barIdx = 0
  eng.prevTenkan = 0.0
  eng.prevKijun = 0.0
  eng.minBandwidth = 1e9
  eng.squeezeCount = 0
  eng.bullBreakouts = 0
  eng.bearBreakouts = 0

proc stepIndicator*(eng: var IndicatorEngine, bar: OhlcvBar): IndicatorSnapshot =
  let t = eng.barIdx
  let cloudMask = CLOUD_RING_LEN - 1

  # 1. Welford Bollinger Bands
  pushWelford(eng.bbWin, bar.close)
  let mid = eng.bbWin.mean
  let sd = sqrt64(varianceWelford(eng.bbWin))
  let upper = mid + eng.bbStdMult * sd
  let lower = mid - eng.bbStdMult * sd
  let width = upper - lower
  let pctB = if width > 1e-12: (bar.close - lower) / width else: 0.5
  let bw = if mid > 1e-12: width / mid else: 0.0

  if eng.bbWin.count == eng.bbWin.period:
    if bw < eng.minBandwidth:
      eng.minBandwidth = bw
    if bw < eng.minBandwidth * 1.18:
      eng.squeezeCount += 1

  # 2. 5-Line Ichimoku Kinko Hyo via O(1) Monotonic Extreme Queues
  let h9 = pushMonoQueue(eng.hh9, t, bar.high)
  let l9 = pushMonoQueue(eng.ll9, t, bar.low)
  let h26 = pushMonoQueue(eng.hh26, t, bar.high)
  let l26 = pushMonoQueue(eng.ll26, t, bar.low)
  let h52 = pushMonoQueue(eng.hh52, t, bar.high)
  let l52 = pushMonoQueue(eng.ll52, t, bar.low)

  let tenkan = 0.5 * (h9 + l9)
  let kijun = 0.5 * (h26 + l26)
  let fwdSpanA = 0.5 * (tenkan + kijun)
  let fwdSpanB = 0.5 * (h52 + l52)

  # Store future cloud shifted +26 periods ahead
  let futureSlot = (t + ICHIMOKU_DISPLACEMENT) and cloudMask
  eng.spanARing[futureSlot] = fwdSpanA
  eng.spanBRing[futureSlot] = fwdSpanB

  # Active cloud at bar t was written 26 bars ago
  let curSlot = t and cloudMask
  let curSpanA = if t >= ICHIMOKU_DISPLACEMENT: eng.spanARing[curSlot] else: fwdSpanA
  let curSpanB = if t >= ICHIMOKU_DISPLACEMENT: eng.spanBRing[curSlot] else: fwdSpanB

  # Chikou span comparison against close[t - 26]
  let lagSlot = (t - ICHIMOKU_DISPLACEMENT) and cloudMask
  let lagClose = if t >= ICHIMOKU_DISPLACEMENT: eng.closeRing[lagSlot] else: bar.close
  eng.closeRing[curSlot] = bar.close
  let chikouDiff = bar.close - lagClose

  # 3. Signal confluence evaluation
  let cloudTop = if curSpanA > curSpanB: curSpanA else: curSpanB
  let cloudBot = if curSpanA < curSpanB: curSpanA else: curSpanB
  var score: int32 = 0

  if t >= 52:
    if bar.close > cloudTop: score += 1
    elif bar.close < cloudBot: score -= 1

    if tenkan > kijun: score += 1
    elif tenkan < kijun: score -= 1

    if chikouDiff > 0.0: score += 1
    elif chikouDiff < 0.0: score -= 1

    if bar.close > upper and bar.close > cloudTop and eng.prevTenkan <= eng.prevKijun:
      eng.bullBreakouts += 1
    elif bar.close < lower and bar.close < cloudBot and eng.prevTenkan >= eng.prevKijun:
      eng.bearBreakouts += 1

    if bar.close > upper and pctB > 1.0:
      eng.bullBreakouts += 1
    elif bar.close < lower and pctB < 0.0:
      eng.bearBreakouts += 1

  eng.prevTenkan = tenkan
  eng.prevKijun = kijun
  eng.barIdx += 1

  IndicatorSnapshot(
    bbUpper: upper,
    bbMiddle: mid,
    bbLower: lower,
    bbPercentB: pctB,
    bbBandwidth: bw,
    tenkanSen: tenkan,
    kijunSen: kijun,
    senkouSpanA: curSpanA,
    senkouSpanB: curSpanB,
    chikouDiff: chikouDiff,
    signalScore: score
  )

{.pop.}
