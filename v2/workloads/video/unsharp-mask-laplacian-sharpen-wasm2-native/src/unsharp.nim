const
  FRAME_W* = 160
  FRAME_H* = 120
  FRAME_PIXELS* = FRAME_W * FRAME_H

type
  UnsharpConfig* = object
    weights*: array[5, int32]
    weightSum*: int32
    amountQ8*: int32
    threshold*: int32
    haloLimit*: int32

  UnsharpStats* = object
    overshootClamps*: uint32
    undershootClamps*: uint32
    coredPixels*: uint32
    edgeEnergy*: uint64

  VideoFrame* = object
    yIn*: array[FRAME_PIXELS, uint8]
    yOut*: array[FRAME_PIXELS, uint8]
    cb*: array[FRAME_PIXELS, uint8]
    cr*: array[FRAME_PIXELS, uint8]

var
  gRowRing*: array[5, array[FRAME_W, int32]]

proc clampByte(v: int32): uint8 {.inline.} =
  if v < 0: 0'u8
  elif v > 255: 255'u8
  else: uint8(v)

proc clampIdx(i, limit: int32): int32 {.inline.} =
  if i < 0: 0
  elif i >= limit: limit - 1
  else: i

proc horzBlurRow(src: ptr UncheckedArray[uint8]; rowY: int32; w: int32;
                 cfg: UnsharpConfig; dstRow: var array[FRAME_W, int32]) =
  let base = rowY * w
  let w0 = cfg.weights[0]
  let w1 = cfg.weights[1]
  let w2 = cfg.weights[2]
  let w3 = cfg.weights[3]
  let w4 = cfg.weights[4]

  for x in 0'i32 ..< w:
    let x0 = clampIdx(x - 2, w)
    let x1 = clampIdx(x - 1, w)
    let x2 = x
    let x3 = clampIdx(x + 1, w)
    let x4 = clampIdx(x + 2, w)
    dstRow[x] = int32(src[base + x0]) * w0 +
                int32(src[base + x1]) * w1 +
                int32(src[base + x2]) * w2 +
                int32(src[base + x3]) * w3 +
                int32(src[base + x4]) * w4

proc applyUnsharpLuma*(frame: var VideoFrame; cfg: UnsharpConfig): UnsharpStats =
  let w = int32(FRAME_W)
  let h = int32(FRAME_H)
  let src = cast[ptr UncheckedArray[uint8]](addr frame.yIn[0])
  let normDenom = cfg.weightSum * cfg.weightSum
  let halfDenom = normDenom shr 1

  var stats: UnsharpStats
  # Prime initial 5-row sliding window (rows -2..2 clamped to [0, h-1])
  for r in 0'i32 ..< 5'i32:
    let sy = clampIdx(r - 2, h)
    horzBlurRow(src, sy, w, cfg, gRowRing[r])

  for y in 0'i32 ..< h:
    let r0 = ((y + 0) mod 5)
    let r1 = ((y + 1) mod 5)
    let r2 = ((y + 2) mod 5)
    let r3 = ((y + 3) mod 5)
    let r4 = ((y + 4) mod 5)

    let ym1 = clampIdx(y - 1, h)
    let yp1 = clampIdx(y + 1, h)
    let rowBase = y * w
    let rowPrev = ym1 * w
    let rowNext = yp1 * w

    let k0 = cfg.weights[0]
    let k1 = cfg.weights[1]
    let k2 = cfg.weights[2]
    let k3 = cfg.weights[3]
    let k4 = cfg.weights[4]

    for x in 0'i32 ..< w:
      let blurSum = gRowRing[r0][x] * k0 +
                    gRowRing[r1][x] * k1 +
                    gRowRing[r2][x] * k2 +
                    gRowRing[r3][x] * k3 +
                    gRowRing[r4][x] * k4
      let blurred = (blurSum + halfDenom) div normDenom
      let orig = int32(src[rowBase + x])
      var detail = orig - blurred

      let absDetail = if detail < 0: -detail else: detail
      if absDetail <= cfg.threshold:
        detail = 0
        inc stats.coredPixels
      elif cfg.threshold > 0:
        if detail > 0:
          detail -= cfg.threshold
        else:
          detail += cfg.threshold

      stats.edgeEnergy += uint64(if detail < 0: -detail else: detail)
      var sharpened = orig + ((detail * cfg.amountQ8 + (if detail >= 0: 128 else: -128)) div 256)

      # Local 3x3 overshoot/undershoot halo clamp
      let xm1 = clampIdx(x - 1, w)
      let xp1 = clampIdx(x + 1, w)

      var localMin = orig
      var localMax = orig

      template updateMinMax(val: int32) =
        if val < localMin: localMin = val
        if val > localMax: localMax = val

      updateMinMax(int32(src[rowPrev + xm1]))
      updateMinMax(int32(src[rowPrev + x]))
      updateMinMax(int32(src[rowPrev + xp1]))
      updateMinMax(int32(src[rowBase + xm1]))
      updateMinMax(int32(src[rowBase + xp1]))
      updateMinMax(int32(src[rowNext + xm1]))
      updateMinMax(int32(src[rowNext + x]))
      updateMinMax(int32(src[rowNext + xp1]))

      let hiBound = localMax + cfg.haloLimit
      let loBound = localMin - cfg.haloLimit
      if sharpened > hiBound:
        sharpened = hiBound
        inc stats.overshootClamps
      elif sharpened < loBound:
        sharpened = loBound
        inc stats.undershootClamps

      frame.yOut[rowBase + x] = clampByte(sharpened)

    # Advance sliding 5-tap row buffer for y + 3
    if y + 1 < h:
      let nextSy = clampIdx(y + 3, h)
      horzBlurRow(src, nextSy, w, cfg, gRowRing[(y + 5) mod 5])

  result = stats

proc synthVideoFrame*(frame: var VideoFrame; frameIdx: int32) =
  let phase = frameIdx * 7
  for y in 0'i32 ..< FRAME_H:
    for x in 0'i32 ..< FRAME_W:
      let idx = y * FRAME_W + x
      var luma: int32 = 128

      # Zone 1 (top-left): diagonal high-contrast bar pattern
      if x < 80 and y < 60:
        let d = (x + y + phase) and 15
        luma = if d < 8: 44 else: 214
      # Zone 2 (top-right): fine 2x2 / 4x4 resolution checkerboard + border
      elif x >= 80 and y < 60:
        let tx = (x - 80) + (frameIdx and 3)
        let ty = y
        let cell = ((tx shr 2) xor (ty shr 2)) and 1
        luma = if cell != 0: 196 else: 58
      # Zone 3 (bottom-left): smooth gradient + crisp step boxes (tests coring vs edges)
      elif x < 80 and y >= 60:
        luma = 32 + ((x * 2 + y) and 127)
        if x >= 24 and x < 56 and y >= 76 and y < 104:
          luma = 228
      # Zone 4 (bottom-right): radial rings + deterministic film grain
      else:
        let dx = x - 120
        let dy = y - 90
        let r2 = dx * dx + dy * dy
        let ring = ((r2 + phase * 11) shr 5) and 1
        luma = if ring != 0: 185 else: 75

      # Add subtle deterministic grain (+-2) except on flat verification patch
      if not (x >= 28 and x < 52 and y >= 80 and y < 100):
        let hash = (uint32(x) * 73856093'u32) xor (uint32(y) * 19349663'u32) xor (uint32(frameIdx) * 83492791'u32)
        let grain = int32(hash and 3'u32) - 1
        luma += grain

      frame.yIn[idx] = clampByte(luma)
      frame.cb[idx] = clampByte(96 + ((x + frameIdx * 3) and 63))
      frame.cr[idx] = clampByte(112 + ((y + frameIdx * 5) and 63))
