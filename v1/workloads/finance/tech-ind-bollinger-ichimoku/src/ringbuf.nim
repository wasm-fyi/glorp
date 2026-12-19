{.push checks: off.}

proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}

template sqrt64*(x: float64): float64 = c_sqrt(x)
template fabs64*(x: float64): float64 = c_fabs(x)
template sin64*(x: float64): float64 = c_sin(x)
template cos64*(x: float64): float64 = c_cos(x)

const
  MAX_BB_WIN* = 64
  MAX_DEQUE_CAP* = 64 # power of 2 >= 52

type
  OhlcvBar* = object
    open*: float64
    high*: float64
    low*: float64
    close*: float64
    volume*: float64

  WelfordWindow* = object
    ring*: array[MAX_BB_WIN, float64]
    period*: int32
    head*: int32
    count*: int32
    stepCounter*: int32
    mean*: float64
    m2*: float64

  MonoDequeEntry* = object
    idx*: int32
    val*: float64

  MonoExtremeQueue* = object
    buf*: array[MAX_DEQUE_CAP, MonoDequeEntry]
    head*: int32
    tail*: int32
    window*: int32
    isMax*: bool

proc initWelford*(w: var WelfordWindow, period: int32) =
  w.period = if period > MAX_BB_WIN: MAX_BB_WIN else: period
  w.head = 0
  w.count = 0
  w.stepCounter = 0
  w.mean = 0.0
  w.m2 = 0.0
  for i in 0 ..< MAX_BB_WIN:
    w.ring[i] = 0.0

proc recomputeWelfordExact(w: var WelfordWindow) =
  var mean = 0.0
  var m2 = 0.0
  let n = w.count
  for i in 0 ..< n:
    let x = w.ring[i]
    let delta = x - mean
    mean += delta / float64(i + 1)
    m2 += delta * (x - mean)
  w.mean = mean
  w.m2 = if m2 > 0.0: m2 else: 0.0

proc pushWelford*(w: var WelfordWindow, x: float64) =
  if w.count < w.period:
    w.ring[w.head] = x
    w.head = (w.head + 1) mod w.period
    w.count += 1
    let delta = x - w.mean
    w.mean += delta / float64(w.count)
    w.m2 += delta * (x - w.mean)
  else:
    let oldVal = w.ring[w.head]
    w.ring[w.head] = x
    w.head = (w.head + 1) mod w.period

    let oldMean = w.mean
    let n = float64(w.period)
    let newMean = oldMean + (x - oldVal) / n
    w.m2 += (x - oldVal) * ((x - newMean) + (oldVal - oldMean))
    w.mean = newMean

    w.stepCounter += 1
    if (w.stepCounter and 63) == 0 or w.m2 < 0.0:
      recomputeWelfordExact(w)

proc varianceWelford*(w: WelfordWindow): float64 {.inline.} =
  if w.count <= 1:
    return 0.0
  let v = w.m2 / float64(w.count)
  if v > 0.0: v else: 0.0

proc initMonoQueue*(q: var MonoExtremeQueue, window: int32, isMax: bool) =
  q.head = 0
  q.tail = 0
  q.window = window
  q.isMax = isMax

proc pushMonoQueue*(q: var MonoExtremeQueue, idx: int32, val: float64): float64 =
  let mask = MAX_DEQUE_CAP - 1
  # Evict expired elements from front
  let minValid = idx - q.window + 1
  while q.head != q.tail and q.buf[q.head].idx < minValid:
    q.head = (q.head + 1) and mask

  # Pop dominated elements from back
  while q.head != q.tail:
    let backIdx = (q.tail - 1) and mask
    let backVal = q.buf[backIdx].val
    let dominated = if q.isMax: (backVal <= val) else: (backVal >= val)
    if not dominated:
      break
    q.tail = backIdx

  q.buf[q.tail] = MonoDequeEntry(idx: idx, val: val)
  q.tail = (q.tail + 1) and mask
  q.buf[q.head].val

{.pop.}
