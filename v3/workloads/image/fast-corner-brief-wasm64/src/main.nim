{.push checks: off.}

import fast9
import rbrief

var
  gFrameA: array[ImgSize, uint8]
  gFrameB: array[ImgSize, uint8]
  gSmoothA: array[ImgSize, uint8]
  gSmoothB: array[ImgSize, uint8]
  gTmpBlur: array[ImgSize, uint16]
  gScoresA: array[ImgSize, int16]
  gScoresB: array[ImgSize, int16]
  gKpsA: array[MaxKeypoints, Keypoint]
  gKpsB: array[MaxKeypoints, Keypoint]
  gDescA: array[MaxKeypoints, BriefDesc]
  gDescB: array[MaxKeypoints, BriefDesc]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc clampU8(v: int32): uint8 {.inline.} =
  if v < 0: 0'u8
  elif v > 255: 255'u8
  else: uint8(v)

proc fastSin32(x_in: float32): float32 {.inline.} =
  const PI = 3.14159265'f32
  const TWO_PI = 6.2831853'f32
  var x = x_in
  let k = float32(int32(x / TWO_PI))
  x -= k * TWO_PI
  if x > PI: x -= TWO_PI
  if x < -PI: x += TWO_PI
  if x > PI * 0.5'f32: x = PI - x
  if x < -PI * 0.5'f32: x = -PI - x
  let x2 = x * x
  x * (1.0'f32 - x2 * (1.0'f32 / 6.0'f32) * (1.0'f32 - x2 * (1.0'f32 / 20.0'f32)))

proc sceneIntensity(fx, fy: float32): float32 =
  var v = 40.0'f32 + 0.8'f32 * fx + 0.6'f32 * fy +
          18.0'f32 * fastSin32(fx * 0.11'f32 + 0.3'f32) * fastSin32(fy * 0.13'f32 + 0.7'f32)
  # Crisp rotated checkerblocks + squares + triangles creating rich FAST corners
  let bx = int32(fx)
  let by = int32(fy)
  if bx >= 18 and bx < 78 and by >= 18 and by < 78:
    if ((((bx - 18) div 12) xor ((by - 18) div 12)) and 1) == 1:
      v += 135.0'f32
      # Nested high-contrast fiducial markers
    if bx >= 24 and bx < 36 and by >= 24 and by < 36:
      v = 235.0'f32
    if bx >= 54 and bx < 66 and by >= 48 and by < 60:
      v = 25.0'f32
    if bx >= 22 and bx < 30 and by >= 56 and by < 64:
      v = 240.0'f32
    if bx >= 58 and bx < 70 and by >= 22 and by < 34:
      v = 15.0'f32
  # Multi-corner star/cross inside [20..76]
  if (bx >= 42 and bx < 54 and by >= 22 and by < 74) or
     (by >= 42 and by < 54 and bx >= 22 and bx < 74):
    if ((bx xor by) and 3) == 0:
      v = 245.0'f32
    else:
      v = 30.0'f32
  # Circular disk and inner ring
  let dx = fx - 48.0'f32
  let dy = fy - 48.0'f32
  let r2 = dx * dx + dy * dy
  if r2 < 120.0'f32 and r2 > 36.0'f32:
    v = 225.0'f32
  if v < 0.0'f32: 0.0'f32
  elif v > 255.0'f32: 255.0'f32
  else: v

proc sampleBilinear(fx, fy: float32): float32 =
  let x0 = int32(fx)
  let y0 = int32(fy)
  let tx = fx - float32(x0)
  let ty = fy - float32(y0)
  let i00 = sceneIntensity(float32(x0), float32(y0))
  let i10 = sceneIntensity(float32(x0 + 1), float32(y0))
  let i01 = sceneIntensity(float32(x0), float32(y0 + 1))
  let i11 = sceneIntensity(float32(x0 + 1), float32(y0 + 1))
  let top = i00 + tx * (i10 - i00)
  let bot = i01 + tx * (i11 - i01)
  top + ty * (bot - top)

proc synthesizeFrames(cosRot, sinRot: float32) =
  let cx = 47.5'f32
  let cy = 47.5'f32
  for y in 0 ..< ImgH:
    for x in 0 ..< ImgW:
      let fx = float32(x)
      let fy = float32(y)
      gFrameA[y * ImgW + x] = clampU8(int32(sceneIntensity(fx, fy) + 0.5'f32))

      # Rotate frameB around center + slight global illumination shift (tests rBRIEF invariance)
      let dx = fx - cx
      let dy = fy - cy
      let sx = cx + dx * cosRot + dy * sinRot
      let sy = cy - dx * sinRot + dy * cosRot
      let valB = sampleBilinear(sx, sy) * 0.92'f32 + 8.0'f32
      gFrameB[y * ImgW + x] = clampU8(int32(valB + 0.5'f32))

proc benchmark*(): uint64 {.exportc.} =
  initBriefPattern()
  var h: uint64 = 14695981039346656037'u64

  # Test two rotation angles (~22 deg and ~37 deg)
  let cosVals = [0.92718385'f32, 0.79863551'f32]
  let sinVals = [0.37460659'f32, 0.60181502'f32]

  for round in 0 ..< 2:
    synthesizeFrames(cosVals[round], sinVals[round])

    gaussianBlur5x5(addr gFrameA, addr gTmpBlur, addr gSmoothA)
    gaussianBlur5x5(addr gFrameB, addr gTmpBlur, addr gSmoothB)

    # Border margin = 13 ensures rotated 10-px BRIEF offsets stay strictly in-bounds
    let nA = detectFast9(addr gSmoothA, addr gScoresA, 10, addr gKpsA, 13)
    let nB = detectFast9(addr gSmoothB, addr gScoresB, 10, addr gKpsB, 13)

    if nA < 16 or nB < 16:
      return 0xDEAD0001'u64 or uint64(round)

    for i in 0 ..< nA:
      computeCentroidOrientation(addr gSmoothA, gKpsA[i])
      extractRBrief(addr gSmoothA, gKpsA[i], gDescA[i])

    for i in 0 ..< nB:
      computeCentroidOrientation(addr gSmoothB, gKpsB[i])
      extractRBrief(addr gSmoothB, gKpsB[i], gDescB[i])

    # Cross-checked Hamming matcher with Lowe ratio test
    var goodMatches: int32 = 0
    for i in 0 ..< nA:
      var bestJ: int32 = -1
      var bestD: int32 = 257
      var secondD: int32 = 257
      for j in 0 ..< nB:
        let d = hammingDistance(gDescA[i], gDescB[j])
        if d < bestD:
          secondD = bestD
          bestD = d
          bestJ = j
        elif d < secondD:
          secondD = d

      if bestJ >= 0 and bestD <= 84 and bestD * 20 <= secondD * 19:
        # Mutual cross-check: verify i is also best match for bestJ
        var revBestI: int32 = -1
        var revBestD: int32 = 257
        for ii in 0 ..< nA:
          let d = hammingDistance(gDescA[ii], gDescB[bestJ])
          if d < revBestD:
            revBestD = d
            revBestI = ii
        if revBestI == i:
          goodMatches += 1
          h = fnv1a64(h, uint64(gKpsA[i].x) or (uint64(gKpsA[i].y) shl 8) or
                         (uint64(gKpsB[bestJ].x) shl 16) or (uint64(gKpsB[bestJ].y) shl 24))
          h = fnv1a64(h, uint64(bestD))

    if goodMatches < 4:
      return 0xDEAD0002'u64 or uint64(round)

    h = fnv1a64(h, uint64(nA))
    h = fnv1a64(h, uint64(nB))
    h = fnv1a64(h, uint64(goodMatches))
    for i in 0 ..< nA:
      for w in 0 ..< 8:
        h = fnv1a64(h, uint64(gDescA[i][w]))
  h
