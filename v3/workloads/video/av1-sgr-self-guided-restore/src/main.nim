import types, sgr

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc sgr_eval_ssd_tail*(clean: ptr uint8, restored: ptr uint8, stride: cint, width: cint, height: cint): uint64 {.importc, cdecl.}
proc sgr_hash_frame_tail*(p: ptr uint8, w: cint, h: cint): uint64 {.importc, cdecl.}

var g_ws: SgrBuffers

proc mix64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc synthTestFrame(ws: var SgrBuffers, frameIdx: int) =
  ## Generates a deterministic 128x128 frame with sharp geometric edges, fine textures,
  ## and simulated AV1 quantization + blocking noise, plus border reflection padding.
  var rng = 0x9E3779B97F4A7C15'u64 xor (uint64(frameIdx) * 0x517CC1B727220A95'u64)

  for y in 0 ..< FRAME_H:
    for x in 0 ..< FRAME_W:
      var val: int32 = 128

      # Smooth sky/ramp background
      val = 60 + int32((x * 3 + y * 2 + frameIdx * 11) and 63)

      # Sharp tilted building / rectangle edge (edge preservation test)
      if x >= 24 and x <= 88 and y >= 20 and y <= 92:
        if x * 2 + y > 130 + frameIdx * 4:
          val = 210
        else:
          val = 45

      # Fine diagonal grating texture inside sub-region
      if x >= 76 and x < 120 and y >= 12 and y < 56:
        if ((x + y + frameIdx) and 3) == 0:
          val += 48
        else:
          val -= 24

      # Circular highlight disc
      let dx = x - (44 + frameIdx * 3)
      let dy = y - 64
      if dx * dx + dy * dy <= 256:
        val = 192 - ((dx * dx + dy * dy) shr 3)

      let cleanPx = uint8(clamp(val, 8, 248))
      ws.refClean[y * FRAME_W + x] = cleanPx

      # Add deterministic quantization + blocking artifacts for SGR restoration
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      let noise = int32((rng shr 58) and 31'u64) - 16
      let blockBias = int32((((x shr 3) xor (y shr 3) xor frameIdx) and 3) * 3 - 4)
      let noisyPx = uint8(clamp(int32(cleanPx) + noise + blockBias, 0, 255))
      ws.src[(y + PAD) * STRIDE + (x + PAD)] = noisyPx

  # Clamp-extend border padding for 5x5 + 3x3 integral image windows
  for y in 0 ..< FRAME_H:
    let sy = y + PAD
    let leftPx = ws.src[sy * STRIDE + PAD]
    let rightPx = ws.src[sy * STRIDE + PAD + FRAME_W - 1]
    for p in 0 ..< PAD:
      ws.src[sy * STRIDE + p] = leftPx
      ws.src[sy * STRIDE + PAD + FRAME_W + p] = rightPx

  for p in 0 ..< PAD:
    let topSrc = PAD * STRIDE
    let botSrc = (PAD + FRAME_H - 1) * STRIDE
    for x in 0 ..< STRIDE:
      ws.src[p * STRIDE + x] = ws.src[topSrc + x]
      ws.src[(PAD + FRAME_H + p) * STRIDE + x] = ws.src[botSrc + x]

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  var digest = 14695981039346656037'u64

  # Run AV1 SGR across 3 frames, 4 64x64 restoration units per frame, selecting best SGR parameter via RDO SSD
  for frameIdx in 0 ..< 3:
    synthTestFrame(g_ws, frameIdx)

    for uy in [0, UNIT_SIZE]:
      for ux in [0, UNIT_SIZE]:
        var bestParam = 0
        var bestSsd = uint64.high

        # Evaluate candidate SGR parameter subsets (4 candidates per unit for RDO selection)
        let baseIdx = ((uy shr 6) * 2 + (ux shr 6) + frameIdx) * 4
        for k in 0 ..< 4:
          let pidx = (baseIdx + k) and 15
          restoreTileUnit(g_ws, ux, uy, pidx)
          let ssd = sgr_eval_ssd_tail(
            addr g_ws.refClean[uy * FRAME_W + ux],
            addr g_ws.dst[uy * FRAME_W + ux],
            cint(FRAME_W),
            cint(UNIT_SIZE),
            cint(UNIT_SIZE)
          )
          if ssd < bestSsd:
            bestSsd = ssd
            bestParam = pidx

        # Re-apply winning RDO parameter to finalize tile
        restoreTileUnit(g_ws, ux, uy, bestParam)
        digest = mix64(digest, uint64(bestParam))
        digest = mix64(digest, bestSsd)

    let hFrameTail = sgr_hash_frame_tail(addr g_ws.dst[0], cint(FRAME_W), cint(FRAME_H))
    let hFrameXxh = XXH64(addr g_ws.dst[0], csize_t(FRAME_W * FRAME_H), uint64(frameIdx + 1))
    digest = mix64(digest, hFrameTail)
    digest = mix64(digest, hFrameXxh)

  return digest
