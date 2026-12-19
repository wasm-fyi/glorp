import types, motion_est

proc obmc_accum_patch_simd*(
  patch: ptr float32,
  win: ptr float32,
  acc_num: ptr float32,
  acc_den: ptr float32,
  len: int32
) {.importc, cdecl.}

var g_ws*: ObmcWorkspace

proc initObmcWindow*(ws: var ObmcWorkspace) =
  # 16x16 raised-cosine OBMC overlap kernel
  for y in 0 ..< OvSz:
    let wy = 0.5'f32 * (1.0'f32 - cosf((2.0'f32 * PI32 * (float32(y) + 0.5'f32)) / float32(OvSz)))
    for x in 0 ..< OvSz:
      let wx = 0.5'f32 * (1.0'f32 - cosf((2.0'f32 * PI32 * (float32(x) + 0.5'f32)) / float32(OvSz)))
      ws.hann_ov[y * OvSz + x] = wy * wx + 1.0e-4'f32

proc runObmcBlend(pairIdx: int32, t: float32): int32 =
  computeBidirectionalMotion(g_ws, pairIdx)
  let f0 = int(pairIdx)
  let f1 = f0 + 1

  for i in 0 ..< FramePixels:
    g_ws.acc_num[i] = 0.0'f32
    g_ws.acc_den[i] = 0.0'f32

  var patch: array[OvSz * OvSz, float32]
  var win_scaled: array[OvSz * OvSz, float32]

  for by in 0 ..< BlocksY:
    let y0 = by * BlockSz
    for bx in 0 ..< BlocksX:
      let x0 = bx * BlockSz
      let mvF = g_ws.mv_fwd[by * BlocksX + bx]
      let mvB = g_ws.mv_bwd[by * BlocksX + bx]

      # Occlusion-aware bidirectional blending weights at fractional time t
      let wTimeF = 1.0'f32 - t
      let wTimeB = t
      let wOcc = mvF.occ
      let wF = wTimeF * (0.5'f32 + 0.5'f32 * wOcc) + (if t < 0.5'f32: 0.5'f32 * (1.0'f32 - wOcc) else: 0.0'f32)
      let wB = wTimeB * (0.5'f32 + 0.5'f32 * wOcc) + (if t >= 0.5'f32: 0.5'f32 * (1.0'f32 - wOcc) else: 0.0'f32)
      let normW = 1.0'f32 / (wF + wB)
      let alphaF = wF * normW
      let alphaB = wB * normW

      # Render 16x16 overlapped patch centered on block (x0..x0+8, y0..y0+8)
      for oy in 0 ..< OvSz:
        var py = y0 - OvHalf + oy
        if py < 0: py = 0
        elif py >= FrameH: py = FrameH - 1
        for ox in 0 ..< OvSz:
          var px = x0 - OvHalf + ox
          if px < 0: px = 0
          elif px >= FrameW: px = FrameW - 1

          let valF = sampleBilinear(g_ws.frames[f0], float32(px) - t * mvF.dx, float32(py) - t * mvF.dy)
          let valB = sampleBilinear(g_ws.frames[f1], float32(px) - (1.0'f32 - t) * mvB.dx, float32(py) - (1.0'f32 - t) * mvB.dy)
          let k = oy * OvSz + ox
          patch[k] = alphaF * valF + alphaB * valB
          win_scaled[k] = g_ws.hann_ov[k]

      # Accumulate row-by-row into frame using relaxed-SIMD FMA helper
      for oy in 0 ..< OvSz:
        let py = y0 - OvHalf + oy
        if py < 0 or py >= FrameH: continue
        let pxStart = x0 - OvHalf
        if pxStart >= 0 and pxStart + OvSz <= FrameW:
          obmc_accum_patch_simd(
            unsafeAddr patch[oy * OvSz],
            unsafeAddr win_scaled[oy * OvSz],
            unsafeAddr g_ws.acc_num[py * FrameW + pxStart],
            unsafeAddr g_ws.acc_den[py * FrameW + pxStart],
            int32(OvSz)
          )
        else:
          for ox in 0 ..< OvSz:
            let px = pxStart + ox
            if px >= 0 and px < FrameW:
              let dstIdx = py * FrameW + px
              let k = oy * OvSz + ox
              g_ws.acc_num[dstIdx] += patch[k] * win_scaled[k]
              g_ws.acc_den[dstIdx] += win_scaled[k]

  for i in 0 ..< FramePixels:
    let d = g_ws.acc_den[i]
    g_ws.out_frame[i] = if d > 1.0e-6'f32: g_ws.acc_num[i] / d else: g_ws.frames[f0][i]

  g_ws.total_interp += 1
  1

proc obmc_interp_bidir_half*(pairIdx: int32, tNum: int32, tDen: int32): int32 {.exportc: "obmc_interp_bidir_half", cdecl.} =
  runObmcBlend(pairIdx, 0.5'f32)

proc obmc_interp_bidir_frac*(pairIdx: int32, tNum: int32, tDen: int32): int32 {.exportc: "obmc_interp_bidir_frac", cdecl.} =
  let t = float32(tNum) / float32(if tDen > 0: tDen else: 1)
  runObmcBlend(pairIdx, t)

proc obmc_scene_cut_blend*(pairIdx: int32, tNum: int32, tDen: int32): int32 {.exportc: "obmc_scene_cut_blend", cdecl.} =
  let f0 = int(pairIdx)
  let f1 = f0 + 1
  let t = float32(tNum) / float32(if tDen > 0: tDen else: 1)
  let srcIdx = if t < 0.5'f32: f0 else: f1
  for i in 0 ..< FramePixels:
    g_ws.out_frame[i] = g_ws.frames[srcIdx][i]
  g_ws.scene_cuts += 1
  g_ws.total_interp += 1
  -1
