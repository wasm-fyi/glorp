import types

proc clampF(v, lo, hi: float32): float32 {.inline.} =
  if v < lo: lo
  elif v > hi: hi
  else: v

proc synthesizeVideoSequence*(ws: var ObmcWorkspace) =
  for f in 0 ..< NumSrcFrames:
    let t = float32(f)
    if f < 6:
      # Shot A: pan across textured landscape + moving checkerboard block + oscillating disc
      let pan_x = t * 2.5'f32
      let box_x = 26.0'f32 + t * 4.5'f32
      let box_y = 28.0'f32 + t * 2.0'f32
      let circ_x = 128.0'f32 - t * 3.8'f32
      let circ_y = 74.0'f32 + 12.0'f32 * sinf(t * 0.5'f32)
      for y in 0 ..< FrameH:
        let fy = float32(y)
        for x in 0 ..< FrameW:
          let fx = float32(x)
          var luma = 58.0'f32 + 24.0'f32 * sinf((fx + pan_x) * 0.085'f32) * cosf(fy * 0.095'f32) +
                     12.0'f32 * cosf((fx - fy + pan_x) * 0.12'f32)
          if fx >= box_x and fx < box_x + 28.0'f32 and fy >= box_y and fy < box_y + 24.0'f32:
            let pat = cosf((fx - box_x) * 0.55'f32) * sinf((fy - box_y) * 0.55'f32)
            luma = 172.0'f32 + 48.0'f32 * pat
          let dx = fx - circ_x
          let dy = fy - circ_y
          let d2 = dx * dx + dy * dy
          if d2 < 225.0'f32:
            luma = 224.0'f32 - 0.35'f32 * d2
          ws.frames[f][y * FrameW + x] = clampF(luma, 0.0'f32, 255.0'f32)
    else:
      # Shot B (after scene cut at frame 5 -> 6): completely different bright diagonal studio & sliding diamond
      let u = float32(f - 6)
      let dia_x = 40.0'f32 + u * 5.0'f32
      let dia_y = 60.0'f32 - u * 2.5'f32
      for y in 0 ..< FrameH:
        let fy = float32(y)
        for x in 0 ..< FrameW:
          let fx = float32(x)
          var luma = 190.0'f32 + 30.0'f32 * sinf((fx * 0.14'f32 - fy * 0.11'f32) + u * 0.3'f32)
          if fabsf(fx - dia_x) + fabsf(fy - dia_y) < 22.0'f32:
            luma = 42.0'f32 + 35.0'f32 * cosf((fx - dia_x) * 0.4'f32)
          ws.frames[f][y * FrameW + x] = clampF(luma, 0.0'f32, 255.0'f32)
