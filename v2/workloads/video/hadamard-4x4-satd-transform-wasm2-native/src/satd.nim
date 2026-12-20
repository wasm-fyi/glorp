const
  FrameW* = 128
  FrameH* = 128
  FramePixels* = FrameW * FrameH

type
  IntraMode* = enum
    imVertical = 0
    imHorizontal = 1
    imDC = 2
    imDiagDownLeft = 3
    imDiagDownRight = 4

  ModeDecision* = object
    bestMode*: IntraMode
    bestSatd*: uint32

proc absI32(x: int32): int32 {.inline.} =
  if x < 0: -x else: x

## Multiplier-free 4x4 2D Walsh-Hadamard SATD over residual = src - pred.
## Standard integer scaling: (sum_abs(H) + 1) >> 1.
proc satd4x4*(src: openArray[uint8], srcOff, srcStride: int,
              pred: openArray[uint8], predOff, predStride: int): uint32 =
  var tmp: array[16, int32]

  # Horizontal 4-point Hadamard butterfly per row
  for r in 0 ..< 4:
    let so = srcOff + r * srcStride
    let po = predOff + r * predStride
    let d0 = int32(src[so + 0]) - int32(pred[po + 0])
    let d1 = int32(src[so + 1]) - int32(pred[po + 1])
    let d2 = int32(src[so + 2]) - int32(pred[po + 2])
    let d3 = int32(src[so + 3]) - int32(pred[po + 3])

    let a0 = d0 + d3
    let a1 = d1 + d2
    let a2 = d1 - d2
    let a3 = d0 - d3

    let base = r shl 2
    tmp[base + 0] = a0 + a1
    tmp[base + 1] = a2 + a3
    tmp[base + 2] = a0 - a1
    tmp[base + 3] = a3 - a2

  # Vertical 4-point Hadamard butterfly per column + accumulate |coeff|
  var sum: int32 = 0
  for c in 0 ..< 4:
    let d0 = tmp[0 + c]
    let d1 = tmp[4 + c]
    let d2 = tmp[8 + c]
    let d3 = tmp[12 + c]

    let a0 = d0 + d3
    let a1 = d1 + d2
    let a2 = d1 - d2
    let a3 = d0 - d3

    sum += absI32(a0 + a1)
    sum += absI32(a2 + a3)
    sum += absI32(a0 - a1)
    sum += absI32(a3 - a2)

  uint32((sum + 1) shr 1)

proc satd16x16*(src: openArray[uint8], srcOff, srcStride: int,
                pred: openArray[uint8], predOff, predStride: int): uint32 =
  var total: uint32 = 0
  for by in 0 ..< 4:
    for bx in 0 ..< 4:
      let dy = by shl 2
      let dx = bx shl 2
      total += satd4x4(
        src, srcOff + dy * srcStride + dx, srcStride,
        pred, predOff + dy * predStride + dx, predStride
      )
  total

## Evaluate 5 H.264 Intra_4x4 prediction modes using top[0..7], left[0..3], topLeft
## and return the mode minimizing 4x4 Walsh-Hadamard SATD.
proc decideIntra4x4*(src: openArray[uint8], srcOff, srcStride: int,
                     top: array[8, uint8], left: array[4, uint8], topLeft: uint8): ModeDecision =
  var pred: array[16, uint8]
  var bestMode = imVertical
  var bestSatd = high(uint32)

  # Mode 0: Vertical
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      pred[(r shl 2) + c] = top[c]
  let sVert = satd4x4(src, srcOff, srcStride, pred, 0, 4)
  if sVert < bestSatd:
    bestSatd = sVert
    bestMode = imVertical

  # Mode 1: Horizontal
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      pred[(r shl 2) + c] = left[r]
  let sHoriz = satd4x4(src, srcOff, srcStride, pred, 0, 4)
  if sHoriz < bestSatd:
    bestSatd = sHoriz
    bestMode = imHorizontal

  # Mode 2: DC (average of 8 boundary samples)
  var dcSum: uint32 = 4
  for i in 0 ..< 4:
    dcSum += uint32(top[i]) + uint32(left[i])
  let dcVal = uint8(dcSum shr 3)
  for i in 0 ..< 16:
    pred[i] = dcVal
  let sDc = satd4x4(src, srcOff, srcStride, pred, 0, 4)
  if sDc < bestSatd:
    bestSatd = sDc
    bestMode = imDC

  # Mode 3: Diagonal Down-Left (filtered 3-tap (a + 2b + c + 2) >> 2)
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      let k = r + c
      if k == 6:
        pred[(r shl 2) + c] = uint8((uint32(top[6]) + 3'u32 * uint32(top[7]) + 2'u32) shr 2)
      else:
        let a = uint32(top[k])
        let b = uint32(top[k + 1])
        let cTap = uint32(top[k + 2])
        pred[(r shl 2) + c] = uint8((a + (b shl 1) + cTap + 2'u32) shr 2)
  let sDdl = satd4x4(src, srcOff, srcStride, pred, 0, 4)
  if sDdl < bestSatd:
    bestSatd = sDdl
    bestMode = imDiagDownLeft

  # Mode 4: Diagonal Down-Right
  # Build 9-sample diagonal context p[-4..+4] = [left[3], left[2], left[1], left[0], topLeft, top[0], top[1], top[2], top[3]]
  var ctx: array[9, uint32]
  ctx[0] = uint32(left[3])
  ctx[1] = uint32(left[2])
  ctx[2] = uint32(left[1])
  ctx[3] = uint32(left[0])
  ctx[4] = uint32(topLeft)
  ctx[5] = uint32(top[0])
  ctx[6] = uint32(top[1])
  ctx[7] = uint32(top[2])
  ctx[8] = uint32(top[3])
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      let idx = 4 + (c - r)
      let p = (ctx[idx - 1] + (ctx[idx] shl 1) + ctx[idx + 1] + 2'u32) shr 2
      pred[(r shl 2) + c] = uint8(p)
  let sDdr = satd4x4(src, srcOff, srcStride, pred, 0, 4)
  if sDdr < bestSatd:
    bestSatd = sDdr
    bestMode = imDiagDownRight

  ModeDecision(bestMode: bestMode, bestSatd: bestSatd)
