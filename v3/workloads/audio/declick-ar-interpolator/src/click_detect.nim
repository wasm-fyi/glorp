import ar_types

proc ar_predict_resid_rsimd(x: ptr float32, n: int32, a: ptr float32, p: int32,
                            residOut: ptr float32) {.importc, cdecl.}

var
  gHistBins: array[256, int32]

proc estimateRobustScale(resid: openArray[float32], startIdx, endIdx: int32): float32 =
  ## Fast quantile-bucket approximation of the median absolute residual (MAD)
  ## immune to large impulsive click outliers.
  var maxVal = 1e-6'f32
  var sumLo = 0.0'f32
  var cntLo = 0
  for i in int(startIdx) ..< int(endIdx):
    let v = resid[i]
    if v > maxVal:
      maxVal = v

  # Two-pass clipped mean + 256-bin histogram over [0, cap]
  let meanRough = maxVal * 0.15'f32 + 1e-5'f32
  for i in int(startIdx) ..< int(endIdx):
    let v = resid[i]
    if v <= meanRough:
      sumLo += v
      inc cntLo
  let cap = if cntLo > 0: (sumLo / float32(cntLo)) * 4.5'f32 + 1e-5'f32 else: meanRough

  for b in 0 ..< 256:
    gHistBins[b] = 0

  var total: int32 = 0
  let invCap = 255.0'f32 / cap
  for i in int(startIdx) ..< int(endIdx):
    let r = resid[i]
    var bin = int32(r * invCap)
    if bin < 0: bin = 0
    elif bin > 255: bin = 255
    inc gHistBins[bin]
    inc total

  let target = total div 2
  var acc: int32 = 0
  var medBin = 0
  for b in 0 ..< 256:
    acc += gHistBins[b]
    if acc >= target:
      medBin = b
      break
  let med = (float32(medBin) + 0.5'f32) * (cap / 255.0'f32)
  if med < 1e-5'f32: 1e-5'f32 else: med

proc detectClicks*(frame: openArray[float32], n: int32,
                   arCoeffs: openArray[float32], order: int32,
                   residBuf: var openArray[float32],
                   spans: var openArray[ClickSpan]): int32 =
  ## Detects impulsive click spans using AR prediction residuals + robust MAD
  ## hysteresis thresholding and morphological gap bridging.
  ar_predict_resid_rsimd(unsafeAddr frame[0], n, unsafeAddr arCoeffs[0], order, addr residBuf[0])

  let guardStart = order + 2
  let guardEnd = n - order - 2
  let mad = estimateRobustScale(residBuf, guardStart, guardEnd)
  let hiThresh = mad * 5.2'f32 + 0.015'f32
  let loThresh = mad * 2.8'f32 + 0.008'f32

  var rawSpans: array[MAX_CLICKS_PER_FRAME, ClickSpan]
  var rawCount: int32 = 0

  var i = guardStart
  while i < guardEnd and rawCount < MAX_CLICKS_PER_FRAME:
    if residBuf[i] > hiThresh:
      var s = i
      var e = i + 1
      var peak = residBuf[i]
      # Expand left & right while above hysteresis low threshold
      while s > guardStart and residBuf[s - 1] > loThresh:
        dec s
        if residBuf[s] > peak: peak = residBuf[s]
      while e < guardEnd and residBuf[e] > loThresh:
        if residBuf[e] > peak: peak = residBuf[e]
        inc e
      # Pad by 1 sample on each side for click-edge transient ringing
      if s > guardStart: dec s
      if e < guardEnd: inc e
      rawSpans[rawCount] = ClickSpan(startIdx: s, endIdx: e, peakResid: peak)
      inc rawCount
      i = e + 1
    else:
      inc i

  if rawCount == 0:
    return 0

  # Merge nearby spans separated by <= 3 samples, keeping total gap <= MAX_GAP
  var outCount: int32 = 0
  spans[0] = rawSpans[0]
  outCount = 1
  for k in 1 ..< int(rawCount):
    let cur = rawSpans[k]
    var prev = spans[outCount - 1]
    if cur.startIdx - prev.endIdx <= 3 and (cur.endIdx - prev.startIdx) <= MAX_GAP:
      prev.endIdx = cur.endIdx
      if cur.peakResid > prev.peakResid:
        prev.peakResid = cur.peakResid
      spans[outCount - 1] = prev
    else:
      if cur.endIdx - cur.startIdx <= MAX_GAP:
        spans[outCount] = cur
        inc outCount
      else:
        # Clamp oversized scratch burst to MAX_GAP centered on peak
        var clamped = cur
        clamped.endIdx = clamped.startIdx + MAX_GAP
        spans[outCount] = clamped
        inc outCount

  outCount
