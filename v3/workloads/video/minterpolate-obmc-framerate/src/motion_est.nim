import types

proc obmc_sad8x8_simd*(a: ptr float32, stride_a: int32, b: ptr float32, stride_b: int32): float32 {.importc, cdecl.}
proc obmc_throw_scenecut*(pair_idx: int32, mad_q: int32) {.importc, cdecl.}

proc sampleBilinear*(frame: openArray[float32], sx, sy: float32): float32 {.inline.} =
  var x = sx
  var y = sy
  if x < 0.0'f32: x = 0.0'f32
  elif x > float32(FrameW - 1): x = float32(FrameW - 1)
  if y < 0.0'f32: y = 0.0'f32
  elif y > float32(FrameH - 1): y = float32(FrameH - 1)

  let x0 = int(x)
  let y0 = int(y)
  let x1 = if x0 + 1 < FrameW: x0 + 1 else: x0
  let y1 = if y0 + 1 < FrameH: y0 + 1 else: y0
  let fx = x - float32(x0)
  let fy = y - float32(y0)

  let v00 = frame[y0 * FrameW + x0]
  let v10 = frame[y0 * FrameW + x1]
  let v01 = frame[y1 * FrameW + x0]
  let v11 = frame[y1 * FrameW + x1]

  let top = v00 + fx * (v10 - v00)
  let bot = v01 + fx * (v11 - v01)
  top + fy * (bot - top)

proc blockSadHalfPel(src, refF: openArray[float32], bx, by: int, dx, dy: float32): float32 =
  let x0 = bx * BlockSz
  let y0 = by * BlockSz
  var sad = 0.0'f32
  for j in 0 ..< BlockSz:
    let py = y0 + j
    for i in 0 ..< BlockSz:
      let px = x0 + i
      let rval = sampleBilinear(refF, float32(px) + dx, float32(py) + dy)
      sad += fabsf(src[py * FrameW + px] - rval)
  sad

proc estimateBlockField(src, refF: openArray[float32], outMv: var array[NumBlocks, MotionVec]) =
  for by in 0 ..< BlocksY:
    let y0 = by * BlockSz
    for bx in 0 ..< BlocksX:
      let x0 = bx * BlockSz
      var bestDx = 0
      var bestDy = 0
      var bestSad = 1.0e18'f32

      # Coarse 2-pixel grid integer search over [-SearchRadius, +SearchRadius]
      var dy = -SearchRadius
      while dy <= SearchRadius:
        var dx = -SearchRadius
        while dx <= SearchRadius:
          let rx = x0 + dx
          let ry = y0 + dy
          if rx >= 0 and rx + BlockSz <= FrameW and ry >= 0 and ry + BlockSz <= FrameH:
            let s = obmc_sad8x8_simd(
              unsafeAddr src[y0 * FrameW + x0], int32(FrameW),
              unsafeAddr refF[ry * FrameW + rx], int32(FrameW)
            ) + 0.12'f32 * float32(dx * dx + dy * dy)
            if s < bestSad:
              bestSad = s
              bestDx = dx
              bestDy = dy
          dx += 2
        dy += 2

      # Local +-1 integer refinement around coarse minimum
      let cDx = bestDx
      let cDy = bestDy
      for ody in -1 .. 1:
        for odx in -1 .. 1:
          let dx = cDx + odx
          let dy = cDy + ody
          let rx = x0 + dx
          let ry = y0 + dy
          if rx >= 0 and rx + BlockSz <= FrameW and ry >= 0 and ry + BlockSz <= FrameH:
            let s = obmc_sad8x8_simd(
              unsafeAddr src[y0 * FrameW + x0], int32(FrameW),
              unsafeAddr refF[ry * FrameW + rx], int32(FrameW)
            ) + 0.12'f32 * float32(dx * dx + dy * dy)
            if s < bestSad:
              bestSad = s
              bestDx = dx
              bestDy = dy

      # Half-pel bilinear refinement (+-0.5)
      var hDx = float32(bestDx)
      var hDy = float32(bestDy)
      var hSad = blockSadHalfPel(src, refF, bx, by, hDx, hDy)
      for sy in -1 .. 1:
        for sx in -1 .. 1:
          if sx == 0 and sy == 0: continue
          let candDx = float32(bestDx) + 0.5'f32 * float32(sx)
          let candDy = float32(bestDy) + 0.5'f32 * float32(sy)
          let s = blockSadHalfPel(src, refF, bx, by, candDx, candDy)
          if s < hSad:
            hSad = s
            hDx = candDx
            hDy = candDy

      outMv[by * BlocksX + bx] = MotionVec(dx: hDx, dy: hDy, sad: hSad, occ: 1.0'f32)

proc median3x3Vectors(mv: var array[NumBlocks, MotionVec], tmp: var array[NumBlocks, MotionVec]) =
  for i in 0 ..< NumBlocks:
    tmp[i] = mv[i]
  for by in 1 ..< BlocksY - 1:
    for bx in 1 ..< BlocksX - 1:
      var xs: array[9, float32]
      var ys: array[9, float32]
      var k = 0
      for oy in -1 .. 1:
        for ox in -1 .. 1:
          let v = tmp[(by + oy) * BlocksX + (bx + ox)]
          xs[k] = v.dx
          ys[k] = v.dy
          k += 1
      # Partial insertion sort for 9-element median
      for i in 1 ..< 9:
        let kx = xs[i]
        let ky = ys[i]
        var j = i - 1
        while j >= 0 and xs[j] > kx:
          xs[j + 1] = xs[j]
          j -= 1
        xs[j + 1] = kx
        j = i - 1
        while j >= 0 and ys[j] > ky:
          ys[j + 1] = ys[j]
          j -= 1
        ys[j + 1] = ky
      let idx = by * BlocksX + bx
      mv[idx].dx = xs[4]
      mv[idx].dy = ys[4]

proc computeBidirectionalMotion*(ws: var ObmcWorkspace, pairIdx: int32) =
  let f0 = int(pairIdx)
  let f1 = f0 + 1

  # Check frame-level MAD for scene cut detection -> throws Wasm 3.0 exception on cut
  var madSum = 0.0'f32
  for i in 0 ..< FramePixels:
    madSum += fabsf(ws.frames[f1][i] - ws.frames[f0][i])
  let mad = madSum / float32(FramePixels)
  if mad > 55.0'f32:
    obmc_throw_scenecut(pairIdx, int32(mad * 100.0'f32))

  estimateBlockField(ws.frames[f0], ws.frames[f1], ws.mv_fwd)
  estimateBlockField(ws.frames[f1], ws.frames[f0], ws.mv_bwd)
  median3x3Vectors(ws.mv_fwd, ws.mv_tmp)
  median3x3Vectors(ws.mv_bwd, ws.mv_tmp)

  # Occlusion confidence from bidirectional vector consistency ||MV_f + MV_b||^2
  for i in 0 ..< NumBlocks:
    let sumX = ws.mv_fwd[i].dx + ws.mv_bwd[i].dx
    let sumY = ws.mv_fwd[i].dy + ws.mv_bwd[i].dy
    let err2 = sumX * sumX + sumY * sumY
    ws.mv_fwd[i].occ = expf(-err2 * 0.08'f32)
    ws.mv_bwd[i].occ = ws.mv_fwd[i].occ
