# Principal Component Analysis (PCA) & Least-Squares Endpoint Refinement
# Computes 3D RGB or 4D RGBA covariance matrix, extracts principal axis via
# power iteration, projects subset pixels to find initial endpoints, and
# refines endpoints with closed-form least squares.

import bc7_tables

type
  RgbaF* = array[4, float32]
  Rgba8* = array[4, uint8]
  Block64* = array[64, uint8]

proc clamp255(x: float32): uint8 {.inline.} =
  if x <= 0.0'f32: return 0'u8
  if x >= 255.0'f32: return 255'u8
  uint8(int32(x + 0.5'f32))

# Fast partition variance heuristic for top-K partition pre-screening
proc partitionVariance*(blk: ptr Block64, part: ptr array[16, uint8], ns: int32, useAlpha: bool): float32 =
  var sum: array[3, RgbaF]
  var sumSq: array[3, RgbaF]
  var cnt: array[3, float32]
  let dims = if useAlpha: 4 else: 3

  for i in 0 ..< 16:
    let s = int32(part[][i])
    cnt[s] += 1.0'f32
    for c in 0 ..< dims:
      let v = float32(blk[][i * 4 + c])
      sum[s][c] += v
      sumSq[s][c] += v * v

  var totalVar = 0.0'f32
  for s in 0 ..< ns:
    if cnt[s] > 0.0'f32:
      let inv = 1.0'f32 / cnt[s]
      for c in 0 ..< dims:
        let m = sum[s][c] * inv
        let v = sumSq[s][c] - sum[s][c] * m
        if v > 0.0'f32:
          totalVar += v
  return totalVar

# PCA dominant-axis endpoint estimation for a subset (3D RGB or 4D RGBA)
proc pcaEndpoints*(
  blk: ptr Block64,
  part: ptr array[16, uint8],
  subsetId: int32,
  useAlpha: bool,
  outE0: var RgbaF,
  outE1: var RgbaF
) =
  let dims = if useAlpha: 4 else: 3
  var mean: RgbaF
  var cnt = 0'i32

  for i in 0 ..< 16:
    if int32(part[][i]) != subsetId: continue
    cnt += 1
    for c in 0 ..< 4:
      mean[c] += float32(blk[][i * 4 + c])

  if cnt == 0:
    for c in 0 ..< 4:
      outE0[c] = 0.0'f32
      outE1[c] = 255.0'f32
    return

  let invCnt = 1.0'f32 / float32(cnt)
  for c in 0 ..< 4:
    mean[c] *= invCnt

  # Build symmetric covariance matrix (dims x dims)
  var cov: array[4, array[4, float32]]
  for i in 0 ..< 16:
    if int32(part[][i]) != subsetId: continue
    var d: RgbaF
    for c in 0 ..< dims:
      d[c] = float32(blk[][i * 4 + c]) - mean[c]
    for r in 0 ..< dims:
      for k in r ..< dims:
        cov[r][k] += d[r] * d[k]
  for r in 0 ..< dims:
    for k in 0 ..< r:
      cov[r][k] = cov[k][r]

  # Power iteration (6 steps) to extract dominant eigenvector
  var axis: RgbaF = [1.0'f32, 1.0'f32, 1.0'f32, if useAlpha: 0.5'f32 else: 0.0'f32]
  for iter in 0 ..< 6:
    var nxt: RgbaF
    for r in 0 ..< dims:
      var acc = 0.0'f32
      for k in 0 ..< dims:
        acc += cov[r][k] * axis[k]
      nxt[r] = acc
    var normSq = 0.0'f32
    for c in 0 ..< dims:
      normSq += nxt[c] * nxt[c]
    if normSq < 1e-6'f32:
      break
    # Deterministic Newton-Raphson inv-sqrt (avoiding platform libm divergence)
    var g = 1.0'f32
    var t = normSq
    while t > 4.0'f32:
      t *= 0.25'f32
      g *= 0.5'f32
    while t < 0.25'f32:
      t *= 4.0'f32
      g *= 2.0'f32
    for nr in 0 ..< 5:
      g = g * (1.5'f32 - 0.5'f32 * normSq * g * g)
    for c in 0 ..< dims:
      axis[c] = nxt[c] * g

  # Project subset pixels onto principal axis to bracket min/max endpoints
  var minT = 1e9'f32
  var maxT = -1e9'f32
  for i in 0 ..< 16:
    if int32(part[][i]) != subsetId: continue
    var dot = 0.0'f32
    for c in 0 ..< dims:
      dot += (float32(blk[][i * 4 + c]) - mean[c]) * axis[c]
    if dot < minT: minT = dot
    if dot > maxT: maxT = dot

  for c in 0 ..< dims:
    var v0 = mean[c] + minT * axis[c]
    var v1 = mean[c] + maxT * axis[c]
    if v0 < 0.0'f32: v0 = 0.0'f32
    if v0 > 255.0'f32: v0 = 255.0'f32
    if v1 < 0.0'f32: v1 = 0.0'f32
    if v1 > 255.0'f32: v1 = 255.0'f32
    outE0[c] = v0
    outE1[c] = v1
  if not useAlpha:
    outE0[3] = 255.0'f32
    outE1[3] = 255.0'f32

# Closed-form Least-Squares endpoint refinement given current quantized indices
proc refineEndpointsLS*(
  blk: ptr Block64,
  part: ptr array[16, uint8],
  subsetId: int32,
  indices: ptr array[16, uint8],
  idxBits: int32,
  useAlpha: bool,
  e0: var RgbaF,
  e1: var RgbaF
) =
  let dims = if useAlpha: 4 else: 3
  var aa = 0.0'f32
  var ab = 0.0'f32
  var bb = 0.0'f32
  var ax: RgbaF
  var bx: RgbaF

  for i in 0 ..< 16:
    if int32(part[][i]) != subsetId: continue
    let w = float32(getWeight(idxBits, int32(indices[][i]))) * (1.0'f32 / 64.0'f32)
    let a = 1.0'f32 - w
    let b = w
    aa += a * a
    ab += a * b
    bb += b * b
    for c in 0 ..< dims:
      let px = float32(blk[][i * 4 + c])
      ax[c] += a * px
      bx[c] += b * px

  let det = aa * bb - ab * ab
  if det > 1e-4'f32:
    let invDet = 1.0'f32 / det
    for c in 0 ..< dims:
      var n0 = (bb * ax[c] - ab * bx[c]) * invDet
      var n1 = (aa * bx[c] - ab * ax[c]) * invDet
      if n0 < 0.0'f32: n0 = 0.0'f32
      if n0 > 255.0'f32: n0 = 255.0'f32
      if n1 < 0.0'f32: n1 = 0.0'f32
      if n1 > 255.0'f32: n1 = 255.0'f32
      e0[c] = n0
      e1[c] = n1

# Quantize floating endpoint channel into `cb` bits with optional p-bit `pbit` (-1 if none)
proc quantizeEndpointChannel*(v: float32, cb: int32, pbit: int32): int32 {.inline.} =
  let maxQ = (1'i32 shl cb) - 1'i32
  if pbit < 0:
    let q = int32((v * float32(maxQ) / 255.0'f32) + 0.5'f32)
    if q < 0: return 0
    if q > maxQ: return maxQ
    return q
  else:
    # Target (q << 1) | pbit in [0 .. (1<<(cb+1))-1]
    let nb = cb + 1
    let maxFull = (1'i32 shl nb) - 1'i32
    var bestQ = 0'i32
    var bestErr = 1000000'i32
    let target = int32(clamp255(v))
    let approx = (target * maxFull + 127) div 255
    let centerQ = approx shr 1
    for dq in -1'i32 .. 1'i32:
      let q = centerQ + dq
      if q < 0 or q > maxQ: continue
      let u = int32(unquantizeChannel((q shl 1) or pbit, nb))
      let d = u - target
      let err = d * d
      if err < bestErr:
        bestErr = err
        bestQ = q
    return bestQ
