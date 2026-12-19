import tables

proc silk_autocorr_rsimd(x: ptr float32, n: int32, order: int32, r: ptr float32) {.importc, cdecl.}

proc levinsonDurbin*(r: openArray[float32], a: var array[LPC_ORDER, float32]): float32 =
  var err = r[0]
  var prev: array[LPC_ORDER, float32]
  for i in 0 ..< LPC_ORDER:
    a[i] = 0.0'f32
    prev[i] = 0.0'f32

  for m in 0 ..< LPC_ORDER:
    var acc = r[m + 1]
    for j in 0 ..< m:
      acc -= prev[j] * r[m - j]
    var k = if err > 1e-9'f32: acc / err else: 0.0'f32
    if k > 0.985'f32: k = 0.985'f32
    if k < -0.985'f32: k = -0.985'f32

    a[m] = k
    for j in 0 ..< m:
      a[j] = prev[j] - k * prev[m - 1 - j]
    for j in 0 .. m:
      prev[j] = a[j]
    err *= (1.0'f32 - k * k)
    if err < 1e-9'f32: err = 1e-9'f32
  err

# Evaluate symmetric/antisymmetric Chebyshev polynomial C(x) where x = cos(w)
proc evalChebyshev(poly: openArray[float32], nCoeffs: int, x: float32): float32 {.inline.} =
  var b1 = 0.0'f32
  var b2 = 0.0'f32
  let twoX = 2.0'f32 * x
  for i in countdown(nCoeffs - 1, 1):
    let b0 = twoX * b1 - b2 + poly[i]
    b2 = b1
    b1 = b0
  x * b1 - b2 + 0.5'f32 * poly[0]

proc lpcToLsf*(a: openArray[float32], lsf: var array[LPC_ORDER, float32]) =
  const M = LPC_ORDER div 2
  var p: array[M + 1, float32]
  var q: array[M + 1, float32]

  # Form A(z) +/- z^{-(N+1)} A(z^{-1}) and deflate (1+z^{-1}) / (1-z^{-1})
  p[0] = 1.0'f32
  q[0] = 1.0'f32
  for i in 1 .. M:
    let aLo = -a[i - 1]
    let aHi = -a[LPC_ORDER - i]
    p[i] = aLo + aHi - p[i - 1]
    q[i] = aLo - aHi + q[i - 1]

  # Map coefficients for Chebyshev evaluation on x in [-1, 1] (reversed order for Clenshaw)
  var cp: array[M + 1, float32]
  var cq: array[M + 1, float32]
  for i in 0 .. M:
    cp[i] = p[M - i]
    cq[i] = q[M - i]

  # Scan 128 frequency grid points in [0, PI] and bisect alternating roots of P and Q
  const GRID = 128
  var rootCount = 0
  var useP = true
  var prevX = 1.0'f32
  var prevVal = evalChebyshev(cp, M + 1, prevX)

  for g in 1 .. GRID:
    let w = (float32(g) / float32(GRID)) * PI_F32
    let x = c_cosf(w)
    let curVal = if useP: evalChebyshev(cp, M + 1, x) else: evalChebyshev(cq, M + 1, x)

    if (prevVal >= 0.0'f32 and curVal <= 0.0'f32) or (prevVal <= 0.0'f32 and curVal >= 0.0'f32):
      # 6-step bisection refinement
      var lo = prevX
      var hi = x
      var flo = prevVal
      for _ in 0 ..< 6:
        let mid = 0.5'f32 * (lo + hi)
        let fmid = if useP: evalChebyshev(cp, M + 1, mid) else: evalChebyshev(cq, M + 1, mid)
        if (flo >= 0.0'f32 and fmid >= 0.0'f32) or (flo <= 0.0'f32 and fmid <= 0.0'f32):
          lo = mid
          flo = fmid
        else:
          hi = mid
      let xRoot = 0.5'f32 * (lo + hi)
      # Approximate acos(x) via safe linear-grid interpolation around interval
      let wLo = (float32(g - 1) / float32(GRID)) * PI_F32
      let wHi = w
      let t = if c_fabsf(prevX - x) > 1e-6'f32: (prevX - xRoot) / (prevX - x) else: 0.5'f32
      lsf[rootCount] = wLo + t * (wHi - wLo)
      inc rootCount
      if rootCount == LPC_ORDER:
        break
      useP = not useP
      prevVal = if useP: evalChebyshev(cp, M + 1, x) else: evalChebyshev(cq, M + 1, x)
      prevX = x
    else:
      prevX = x
      prevVal = curVal

  # Fallback fill & strict monotonic stabilization
  while rootCount < LPC_ORDER:
    lsf[rootCount] = (float32(rootCount + 1) / float32(LPC_ORDER + 1)) * PI_F32
    inc rootCount

  const MIN_GAP = 0.018'f32
  if lsf[0] < MIN_GAP: lsf[0] = MIN_GAP
  for i in 1 ..< LPC_ORDER:
    if lsf[i] < lsf[i - 1] + MIN_GAP:
      lsf[i] = lsf[i - 1] + MIN_GAP
  if lsf[LPC_ORDER - 1] > PI_F32 - MIN_GAP:
    lsf[LPC_ORDER - 1] = PI_F32 - MIN_GAP
    for i in countdown(LPC_ORDER - 2, 0):
      if lsf[i] > lsf[i + 1] - MIN_GAP:
        lsf[i] = lsf[i + 1] - MIN_GAP

proc quantizeLsf*(
    lsfIn: openArray[float32],
    prevLsf: var array[LPC_ORDER, float32],
    lsfOut: var array[LPC_ORDER, float32]
): uint32 =
  var target: array[LPC_ORDER, float32]
  for k in 0 ..< LPC_ORDER:
    let pred = 0.55'f32 * prevLsf[k] + 0.45'f32 * gLsfMean[k]
    target[k] = lsfIn[k] - pred

  # Stage 0 coarse VQ
  var best0 = 0
  var bestDist0 = 1e30'f32
  for c in 0 ..< LSF_STAGE0_N:
    var d = 0.0'f32
    for k in 0 ..< LPC_ORDER:
      let diff = target[k] - gLsfStage0[c][k]
      # Lower frequencies weighted higher per Bark auditory sensitivity
      let w = 1.6'f32 - 0.06'f32 * float32(k)
      d += w * diff * diff
    if d < bestDist0:
      bestDist0 = d
      best0 = c

  # Stage 1 residual VQ
  var res: array[LPC_ORDER, float32]
  for k in 0 ..< LPC_ORDER:
    res[k] = target[k] - gLsfStage0[best0][k]

  var best1 = 0
  var bestDist1 = 1e30'f32
  for c in 0 ..< LSF_STAGE1_N:
    var d = 0.0'f32
    for k in 0 ..< LPC_ORDER:
      let diff = res[k] - gLsfStage1[c][k]
      d += diff * diff
    if d < bestDist1:
      bestDist1 = d
      best1 = c

  for k in 0 ..< LPC_ORDER:
    let pred = 0.55'f32 * prevLsf[k] + 0.45'f32 * gLsfMean[k]
    lsfOut[k] = pred + gLsfStage0[best0][k] + gLsfStage1[best1][k]

  const MIN_GAP = 0.018'f32
  if lsfOut[0] < MIN_GAP: lsfOut[0] = MIN_GAP
  for k in 1 ..< LPC_ORDER:
    if lsfOut[k] < lsfOut[k - 1] + MIN_GAP:
      lsfOut[k] = lsfOut[k - 1] + MIN_GAP
  if lsfOut[LPC_ORDER - 1] > PI_F32 - MIN_GAP:
    lsfOut[LPC_ORDER - 1] = PI_F32 - MIN_GAP
    for k in countdown(LPC_ORDER - 2, 0):
      if lsfOut[k] > lsfOut[k + 1] - MIN_GAP:
        lsfOut[k] = lsfOut[k + 1] - MIN_GAP

  for k in 0 ..< LPC_ORDER:
    prevLsf[k] = lsfOut[k]

  uint32((best0 shl 4) or best1)

proc lsfToLpc*(lsf: openArray[float32], a: var array[LPC_ORDER, float32]) =
  const M = LPC_ORDER div 2
  var f1: array[M + 2, float32]
  var f2: array[M + 2, float32]
  f1[0] = 1.0'f32
  f2[0] = 1.0'f32
  f1[1] = -2.0'f32 * c_cosf(lsf[0])
  f2[1] = -2.0'f32 * c_cosf(lsf[1])

  for i in 1 ..< M:
    let c1 = -2.0'f32 * c_cosf(lsf[2 * i])
    let c2 = -2.0'f32 * c_cosf(lsf[2 * i + 1])
    f1[i + 1] = c1 * f1[i] + 2.0'f32 * f1[i - 1]
    f2[i + 1] = c2 * f2[i] + 2.0'f32 * f2[i - 1]
    for j in countdown(i, 2):
      f1[j] = f1[j] + c1 * f1[j - 1] + f1[j - 2]
      f2[j] = f2[j] + c2 * f2[j - 1] + f2[j - 2]
    f1[1] = f1[1] + c1
    f2[1] = f2[1] + c2

  # Convert F1*(1+z^-1) and F2*(1-z^-1) back to LPC predictor a[0..15]
  var p1: array[M + 2, float32]
  var p2: array[M + 2, float32]
  p1[0] = 1.0'f32
  p2[0] = 1.0'f32
  for i in 1 .. M:
    p1[i] = f1[i] + f1[i - 1]
    p2[i] = f2[i] - f2[i - 1]

  for i in 0 ..< M:
    let aLo = -0.5'f32 * (p1[i + 1] + p2[i + 1])
    let aHi = -0.5'f32 * (p1[i + 1] - p2[i + 1])
    a[i] = aLo
    a[LPC_ORDER - 1 - i] = aHi

proc analyzeLpcFrame*(
    samples: ptr float32,
    winBuf: var array[FRAME_LEN, float32],
    aOut: var array[LPC_ORDER, float32],
    lsfOut: var array[LPC_ORDER, float32]
) =
  let sArr = cast[ptr UncheckedArray[float32]](samples)
  for n in 0 ..< FRAME_LEN:
    winBuf[n] = sArr[n] * gSineWindow[n]
  var r: array[LPC_ORDER + 1, float32]
  silk_autocorr_rsimd(addr winBuf[0], int32(FRAME_LEN), int32(LPC_ORDER), addr r[0])
  discard levinsonDurbin(r, aOut)
  lpcToLsf(aOut, lsfOut)
