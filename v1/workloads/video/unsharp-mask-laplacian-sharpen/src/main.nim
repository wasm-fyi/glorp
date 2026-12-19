import unsharp

proc glorp_heap_reset() {.importc.}

var
  gFrame: VideoFrame

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKat(): bool =
  # Flat frame must produce zero detail and identical luma + untouched chroma
  for i in 0 ..< FRAME_PIXELS:
    gFrame.yIn[i] = 120'u8
    gFrame.cb[i] = 140'u8
    gFrame.cr[i] = 105'u8

  let cfg = UnsharpConfig(
    weights: [1'i32, 4, 6, 4, 1],
    weightSum: 16,
    amountQ8: 512,
    threshold: 4,
    haloLimit: 10
  )
  let stFlat = applyUnsharpLuma(gFrame, cfg)
  if stFlat.overshootClamps != 0 or stFlat.undershootClamps != 0 or stFlat.edgeEnergy != 0'u64:
    return false
  for i in 0 ..< FRAME_PIXELS:
    if gFrame.yOut[i] != 120'u8 or gFrame.cb[i] != 140'u8 or gFrame.cr[i] != 105'u8:
      return false

  # Sharp vertical step edge: left=40, right=210, strict haloLimit=6
  for y in 0'i32 ..< FRAME_H:
    for x in 0'i32 ..< FRAME_W:
      gFrame.yIn[y * FRAME_W + x] = if x < 80: 40'u8 else: 210'u8

  let stEdge = applyUnsharpLuma(gFrame, cfg)
  if stEdge.overshootClamps == 0 or stEdge.undershootClamps == 0:
    return false
  for i in 0 ..< FRAME_PIXELS:
    let v = int32(gFrame.yOut[i])
    if v < (40 - cfg.haloLimit) or v > (210 + cfg.haloLimit):
      return false
  return true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyKat():
    return 0xDEAD0001'u64

  const presets = [
    UnsharpConfig(weights: [1'i32, 4, 6, 4, 1], weightSum: 16, amountQ8: 384, threshold: 3, haloLimit: 12),
    UnsharpConfig(weights: [1'i32, 4, 6, 4, 1], weightSum: 16, amountQ8: 640, threshold: 2, haloLimit: 8),
    UnsharpConfig(weights: [1'i32, 6, 10, 6, 1], weightSum: 24, amountQ8: 512, threshold: 5, haloLimit: 4),
    UnsharpConfig(weights: [1'i32, 3, 4, 3, 1], weightSum: 12, amountQ8: 768, threshold: 1, haloLimit: 0)
  ]

  var h = 14695981039346656037'u64

  for f in 0'i32 ..< 6'i32:
    synthVideoFrame(gFrame, f)
    let cfg = presets[f and 3]

    # Snapshot chroma checksum before sharpening to ensure luma-only invariance
    var chromaSumBefore = 0'u64
    for i in 0 ..< FRAME_PIXELS:
      chromaSumBefore += uint64(gFrame.cb[i]) + (uint64(gFrame.cr[i]) shl 8)

    let stats = applyUnsharpLuma(gFrame, cfg)

    var chromaSumAfter = 0'u64
    for i in 0 ..< FRAME_PIXELS:
      chromaSumAfter += uint64(gFrame.cb[i]) + (uint64(gFrame.cr[i]) shl 8)
    if chromaSumBefore != chromaSumAfter:
      return 0xDEAD0002'u64

    h = fnv64(h, uint64(stats.overshootClamps))
    h = fnv64(h, uint64(stats.undershootClamps))
    h = fnv64(h, uint64(stats.coredPixels))
    h = fnv64(h, stats.edgeEnergy)

    var i = 0
    while i < FRAME_PIXELS:
      let packed = uint64(gFrame.yOut[i]) or
                   (uint64(gFrame.yOut[i + 1]) shl 8) or
                   (uint64(gFrame.cb[i]) shl 16) or
                   (uint64(gFrame.cr[i]) shl 24)
      h = fnv64(h, packed)
      i += 4

  result = h
