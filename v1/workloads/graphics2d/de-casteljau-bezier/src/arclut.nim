import bezier

type
  ArcLut* = object
    samples*: array[MaxSamples, SamplePt]
    cumLen*: array[MaxSamples, float64]
    count*: int
    totalLen*: float64

proc buildArcLut*(lut: var ArcLut, n: int) =
  lut.count = n
  if n <= 0:
    lut.totalLen = 0.0
    return
  lut.cumLen[0] = 0.0
  var acc = 0.0
  for i in 1 ..< n:
    let dx = lut.samples[i].x - lut.samples[i - 1].x
    let dy = lut.samples[i].y - lut.samples[i - 1].y
    acc += fsqrtNr(dx * dx + dy * dy)
    lut.cumLen[i] = acc
  lut.totalLen = acc

proc lookupTByArcLength*(lut: ArcLut, sTarget: float64): float64 =
  if lut.count <= 1 or lut.totalLen <= 1e-12:
    return 0.0
  if sTarget <= 0.0: return 0.0
  if sTarget >= lut.totalLen: return 1.0

  var lo = 0
  var hi = lut.count - 1
  while lo + 1 < hi:
    let mid = (lo + hi) shr 1
    if lut.cumLen[mid] <= sTarget:
      lo = mid
    else:
      hi = mid

  let s0 = lut.cumLen[lo]
  let s1 = lut.cumLen[hi]
  let denom = s1 - s0
  if denom <= 1e-15:
    return lut.samples[lo].t
  let alpha = (sTarget - s0) / denom
  lut.samples[lo].t + alpha * (lut.samples[hi].t - lut.samples[lo].t)

proc resampleCubicUniform*(c: CubicBezier, lut: ArcLut, nSteps: int, outPts: var openArray[Vec2]): int =
  if nSteps < 2 or lut.count < 2:
    return 0
  let cnt = if nSteps <= outPts.len: nSteps else: outPts.len
  for i in 0 ..< cnt:
    let s = lut.totalLen * (float64(i) / float64(cnt - 1))
    let t = lookupTByArcLength(lut, s)
    outPts[i] = evalCubic(c, t)
  cnt
