{.push checks: off.}

const
  ImgW* = 96
  ImgH* = 96
  ImgSize* = ImgW * ImgH
  MaxKeypoints* = 128

type
  Keypoint* = object
    x*: int16
    y*: int16
    score*: int32
    angleCos*: float32
    angleSin*: float32

# 16-pixel Bresenham circle offsets (radius 3)
const CircleDx: array[16, int32] = [0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1]
const CircleDy: array[16, int32] = [-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3]

proc isFast9Corner(img: ptr array[ImgSize, uint8], x, y, thresh: int32): bool {.inline.} =
  let c = int32(img[y * ImgW + x])
  let hi = c + thresh
  let lo = c - thresh

  # High-speed cardinal rejection test (indices 0, 4, 8, 12)
  let p0 = int32(img[(y + CircleDy[0]) * ImgW + (x + CircleDx[0])])
  let p4 = int32(img[(y + CircleDy[4]) * ImgW + (x + CircleDx[4])])
  let p8 = int32(img[(y + CircleDy[8]) * ImgW + (x + CircleDx[8])])
  let p12 = int32(img[(y + CircleDy[12]) * ImgW + (x + CircleDx[12])])

  var cntHi = int32(p0 > hi) + int32(p4 > hi) + int32(p8 > hi) + int32(p12 > hi)
  var cntLo = int32(p0 < lo) + int32(p4 < lo) + int32(p8 < lo) + int32(p12 < lo)
  if cntHi < 3 and cntLo < 3:
    return false

  # Full 16-pixel ring test (unrolled twice for 9-contiguous wraparound)
  var runHi: int32 = 0
  var runLo: int32 = 0
  for i in 0 ..< 25:
    let idx = i and 15
    let v = int32(img[(y + CircleDy[idx]) * ImgW + (x + CircleDx[idx])])
    if v > hi:
      runHi += 1
      if runHi >= 9: return true
    else:
      runHi = 0
    if v < lo:
      runLo += 1
      if runLo >= 9: return true
    else:
      runLo = 0
  false

proc fast9Score*(img: ptr array[ImgSize, uint8], x, y, initThresh: int32): int32 =
  var lo = initThresh
  var hi: int32 = 255
  while lo < hi:
    let mid = (lo + hi + 1) shr 1
    if isFast9Corner(img, x, y, mid):
      lo = mid
    else:
      hi = mid - 1
  lo

proc detectFast9*(
  img: ptr array[ImgSize, uint8],
  scores: ptr array[ImgSize, int16],
  thresh: int32,
  keypoints: ptr array[MaxKeypoints, Keypoint],
  borderMargin: int32
): int32 =
  # Zero score grid
  for i in 0 ..< ImgSize:
    scores[i] = 0

  # Pass 1: Compute FAST-9 score grid
  for y in borderMargin ..< (ImgH - borderMargin):
    let rowBase = y * ImgW
    for x in borderMargin ..< (ImgW - borderMargin):
      if isFast9Corner(img, x, y, thresh):
        scores[rowBase + x] = int16(fast9Score(img, x, y, thresh))

  # Pass 2: 3x3 Non-Maximum Suppression + bounded insertion into top-K list
  var count: int32 = 0
  for y in borderMargin ..< (ImgH - borderMargin):
    let rowBase = y * ImgW
    for x in borderMargin ..< (ImgW - borderMargin):
      let s = int32(scores[rowBase + x])
      if s <= 0:
        continue
      var isMax = true
      for dy in -1 .. 1:
        let nb = (y + dy) * ImgW
        for dx in -1 .. 1:
          if dx == 0 and dy == 0:
            continue
          if int32(scores[nb + x + dx]) >= s:
            # Tie-break strictly by raster order for earlier pixels
            if int32(scores[nb + x + dx]) > s or (dy < 0 or (dy == 0 and dx < 0)):
              isMax = false
              break
        if not isMax:
          break
      if not isMax:
        continue

      let kp = Keypoint(x: int16(x), y: int16(y), score: s, angleCos: 1.0'f32, angleSin: 0.0'f32)
      if count < MaxKeypoints:
        var pos = count
        while pos > 0 and keypoints[pos - 1].score < kp.score:
          keypoints[pos] = keypoints[pos - 1]
          pos -= 1
        keypoints[pos] = kp
        count += 1
      elif kp.score > keypoints[MaxKeypoints - 1].score:
        var pos = MaxKeypoints - 1
        while pos > 0 and keypoints[pos - 1].score < kp.score:
          keypoints[pos] = keypoints[pos - 1]
          pos -= 1
        keypoints[pos] = kp
  count
