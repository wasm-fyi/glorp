import tag36h11
import quad_fit

type
  Homography3x3* = object
    h*: array[9, float32]
    valid*: bool

# Direct Linear Transform (DLT) mapping canonical tag square [-1, 1]^2 -> image quad corners
proc computeHomography*(quad: Quad2D): Homography3x3 =
  result.valid = false
  let srcPts = [
    (-1.0'f32, -1.0'f32),
    ( 1.0'f32, -1.0'f32),
    ( 1.0'f32,  1.0'f32),
    (-1.0'f32,  1.0'f32)
  ]

  var a: array[8, array[9, float32]]
  for i in 0 ..< 4:
    let sx = srcPts[i][0]
    let sy = srcPts[i][1]
    let dx = quad.corners[i].x
    let dy = quad.corners[i].y

    let r0 = i * 2
    a[r0][0] = sx; a[r0][1] = sy; a[r0][2] = 1.0'f32
    a[r0][3] = 0.0'f32; a[r0][4] = 0.0'f32; a[r0][5] = 0.0'f32
    a[r0][6] = -dx * sx; a[r0][7] = -dx * sy; a[r0][8] = dx

    let r1 = r0 + 1
    a[r1][0] = 0.0'f32; a[r1][1] = 0.0'f32; a[r1][2] = 0.0'f32
    a[r1][3] = sx; a[r1][4] = sy; a[r1][5] = 1.0'f32
    a[r1][6] = -dy * sx; a[r1][7] = -dy * sy; a[r1][8] = dy

  # 8x8 Gaussian elimination with partial pivoting
  for col in 0 ..< 8:
    var pivRow = col
    var pivVal = if a[col][col] < 0.0'f32: -a[col][col] else: a[col][col]
    for r in col + 1 ..< 8:
      let v = if a[r][col] < 0.0'f32: -a[r][col] else: a[r][col]
      if v > pivVal:
        pivVal = v
        pivRow = r
    if pivVal < 1e-7'f32: return
    if pivRow != col:
      for k in col ..< 9:
        let t = a[col][k]
        a[col][k] = a[pivRow][k]
        a[pivRow][k] = t

    let invPiv = 1.0'f32 / a[col][col]
    for k in col ..< 9:
      a[col][k] *= invPiv

    for r in 0 ..< 8:
      if r == col: continue
      let f = a[r][col]
      if f != 0.0'f32:
        for k in col ..< 9:
          a[r][k] -= f * a[col][k]

  for i in 0 ..< 8:
    result.h[i] = a[i][8]
  result.h[8] = 1.0'f32
  result.valid = true

proc projectH*(hm: Homography3x3; tx, ty: float32): tuple[x, y: float32] {.inline.} =
  let w = hm.h[6] * tx + hm.h[7] * ty + hm.h[8]
  let invW = if w != 0.0'f32: 1.0'f32 / w else: 1.0'f32
  result.x = (hm.h[0] * tx + hm.h[1] * ty + hm.h[2]) * invW
  result.y = (hm.h[3] * tx + hm.h[4] * ty + hm.h[5]) * invW

proc sampleBilinear(gray: openArray[uint8]; fx, fy: float32): float32 {.inline.} =
  let x0 = int32(fx)
  let y0 = int32(fy)
  if x0 < 0 or y0 < 0 or x0 + 1 >= ImgW or y0 + 1 >= ImgH:
    return 128.0'f32
  let ax = fx - float32(x0)
  let ay = fy - float32(y0)
  let i00 = float32(gray[int(y0) * ImgW + int(x0)])
  let i10 = float32(gray[int(y0) * ImgW + int(x0 + 1)])
  let i01 = float32(gray[int(y0 + 1) * ImgW + int(x0)])
  let i11 = float32(gray[int(y0 + 1) * ImgW + int(x0 + 1)])
  let top = i00 + ax * (i10 - i00)
  let bot = i01 + ax * (i11 - i01)
  result = top + ay * (bot - top)

type
  TagDetection* = object
    tagId*: int32
    hamming*: int32
    rotation*: int32
    cx*: float32
    cy*: float32

proc sampleAndDecodeQuad*(gray: openArray[uint8]; quad: Quad2D): TagDetection =
  result.tagId = -1
  result.hamming = -10
  let hm = computeHomography(quad)
  if not hm.valid:
    result.hamming = -1
    return

  # Sample 8x8 inner grid (border ring = black, quiet border just outside = white)
  var borderBlackSum = 0.0'f32
  var borderBlackCnt = 0
  var whiteRefSum = 0.0'f32
  var whiteRefCnt = 0

  # Sample 8x8 black border + 6x6 payload
  var payloadVals: array[36, float32]
  for gy in 0 ..< 8:
    let ty = -1.0'f32 + (float32(gy) + 0.5'f32) * 0.25'f32
    for gx in 0 ..< 8:
      let tx = -1.0'f32 + (float32(gx) + 0.5'f32) * 0.25'f32
      let p = projectH(hm, tx, ty)
      let lum = sampleBilinear(gray, p.x, p.y)
      if gx == 0 or gx == 7 or gy == 0 or gy == 7:
        borderBlackSum += lum
        borderBlackCnt += 1
      else:
        let idx = (gy - 1) * 6 + (gx - 1)
        payloadVals[idx] = lum

  # Sample outer white quiet zone around [-1.15, 1.15]
  for k in 0 ..< 8:
    let t = -0.875'f32 + float32(k) * 0.25'f32
    let pTop = projectH(hm, t, -1.125'f32)
    let pBot = projectH(hm, t, 1.125'f32)
    whiteRefSum += sampleBilinear(gray, pTop.x, pTop.y) + sampleBilinear(gray, pBot.x, pBot.y)
    whiteRefCnt += 2

  let blackMean = borderBlackSum / float32(borderBlackCnt)
  let whiteMean = whiteRefSum / float32(whiteRefCnt)
  if whiteMean - blackMean < 25.0'f32:
    result.hamming = -2
    result.rotation = int32(whiteMean - blackMean)
    return
  let midThresh = 0.5'f32 * (blackMean + whiteMean)

  var observed = 0'u64
  for i in 0 ..< 36:
    if payloadVals[i] > midThresh:
      observed = observed or (1'u64 shl i)

  let m = decode36h11(observed, 2'i32)
  if m.found:
    let center = projectH(hm, 0.0'f32, 0.0'f32)
    result.tagId = m.tagId
    result.hamming = m.hamming
    result.rotation = m.rotation
    result.cx = center.x
    result.cy = center.y
