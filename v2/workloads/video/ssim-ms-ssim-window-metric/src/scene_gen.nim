import types

proc glorpSin(x: float64): float64 {.importc: "sin", cdecl.}
proc glorpCos(x: float64): float64 {.importc: "cos", cdecl.}

proc splitmix(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  result = z xor (z shr 31)

proc clamp255(v: float32): float32 {.inline.} =
  if v < 0.0'f32: return 0.0'f32
  if v > 255.0'f32: return 255.0'f32
  result = v

# Synthesizes a rich naturalistic 256x256 YCbCr 4:2:0 video frame containing:
# - Smooth sky/vignette luminance gradients
# - Concentric zone-plate frequency sweeps
# - Sharp geometric block edges (simulating architectural lines)
# - Procedural foliage/micro-texture noise
proc synthesizeYuvFrame*(frame: var YuvFrame; frameIdx: int32; seed: uint64) =
  var rng = seed
  let shiftX = float64(frameIdx) * 11.0'f64
  let shiftY = float64(frameIdx) * 7.0'f64

  for y in 0 ..< FrameH:
    let fy = float64(y)
    let ny = fy / float64(FrameH)
    for x in 0 ..< FrameW:
      let fx = float64(x)
      let nx = fx / float64(FrameW)

      # Smooth illumination background + vignette
      let dx = nx - 0.5'f64
      let dy = ny - 0.5'f64
      let rad2 = dx * dx + dy * dy
      var luma = 124.0'f64 + 42.0'f64 * (nx - 0.5'f64) - 28.0'f64 * (ny - 0.5'f64) - 55.0'f64 * rad2

      # Concentric zone-plate frequency sweep in upper-left quadrant
      let zx = fx - (82.0'f64 + shiftX)
      let zy = fy - (78.0'f64 + shiftY)
      let zr2 = zx * zx + zy * zy
      if zr2 < 4900.0'f64:
        luma += 34.0'f64 * glorpCos(0.011'f64 * zr2)

      # Sharp high-contrast architectural bars in lower-right quadrant
      if x >= 132 and x < 236 and y >= 124 and y < 232:
        let bx = ((x + int32(frameIdx) * 3) shr 3) and 1
        let by = ((y + int32(frameIdx) * 2) shr 4) and 1
        if (bx xor by) != 0:
          luma += 46.0'f64
        else:
          luma -= 38.0'f64

      # Diagonal edge & mid-frequency wave texture
      if x + y > 240 and x + y < 290:
        luma += 26.0'f64 * glorpSin(0.18'f64 * (fx - fy) + float64(frameIdx))

      # Fine pseudo-random organic grain
      let noise = float64(int32(splitmix(rng) and 15'u64) - 7'i32) * 0.65'f64
      frame.y[y * FrameW + x] = clamp255(float32(luma + noise))

  # Synthesize 4:2:0 chroma planes (Cb, Cr)
  for y in 0 ..< ChromaH:
    let ny = float64(y) / float64(ChromaH)
    for x in 0 ..< ChromaW:
      let nx = float64(x) / float64(ChromaW)
      let cb = 128.0'f64 + 34.0'f64 * glorpSin(3.141592653589793'f64 * (nx + 0.5'f64 * ny) + float64(frameIdx) * 0.4'f64) +
               14.0'f64 * glorpCos(6.283185307179586'f64 * nx)
      let cr = 128.0'f64 + 30.0'f64 * glorpCos(3.141592653589793'f64 * (ny - 0.6'f64 * nx) + float64(frameIdx) * 0.3'f64) -
               12.0'f64 * glorpSin(6.283185307179586'f64 * ny)
      frame.cb[y * ChromaW + x] = clamp255(float32(cb))
      frame.cr[y * ChromaW + x] = clamp255(float32(cr))

proc applyBoxBlur(src: openArray[float32]; dst: var openArray[float32]; w, h, radius: int32) =
  let inv = 1.0'f32 / float32((2 * radius + 1) * (2 * radius + 1))
  for y in 0 ..< h:
    for x in 0 ..< w:
      var acc = 0.0'f32
      for dy in -radius .. radius:
        var sy = y + dy
        if sy < 0: sy = 0
        elif sy >= h: sy = h - 1
        let rowOff = sy * w
        for dx in -radius .. radius:
          var sx = x + dx
          if sx < 0: sx = 0
          elif sx >= w: sx = w - 1
          acc += src[rowOff + sx]
      dst[y * w + x] = clamp255(acc * inv)

proc applyBlockQuant(src: openArray[float32]; dst: var openArray[float32]; w, h: int32; qStep: float32) =
  let invQ = 1.0'f32 / qStep
  var by = 0'i32
  while by < h:
    var bx = 0'i32
    while bx < w:
      # Compute 8x8 block DC mean & quantize AC residuals coarsely (simulating block-DCT coding)
      var mean = 0.0'f32
      for y in 0 ..< 8:
        for x in 0 ..< 8:
          mean += src[(by + y) * w + (bx + x)]
      mean *= (1.0'f32 / 64.0'f32)
      let qMean = float32(int32(mean * 0.25'f32 + 0.5'f32)) * 4.0'f32
      for y in 0 ..< 8:
        for x in 0 ..< 8:
          let idx = (by + y) * w + (bx + x)
          let ac = src[idx] - mean
          var qac: float32
          if ac >= 0.0'f32:
            qac = float32(int32(ac * invQ + 0.35'f32)) * qStep
          else:
            qac = -float32(int32((-ac) * invQ + 0.35'f32)) * qStep
          dst[idx] = clamp255(qMean + qac)
      bx += 8
    by += 8

# Apply a realistic video distortion profile to src -> dst
proc applyDistortion*(src: YuvFrame; dst: var YuvFrame; kind: DistortionKind; seed: uint64) =
  var rng = seed
  case kind
  of dkIdentity:
    for i in 0 ..< FramePixels: dst.y[i] = src.y[i]
    for i in 0 ..< ChromaPixels:
      dst.cb[i] = src.cb[i]
      dst.cr[i] = src.cr[i]

  of dkBlockyQuant:
    applyBlockQuant(src.y, dst.y, FrameW, FrameH, 14.0'f32)
    applyBlockQuant(src.cb, dst.cb, ChromaW, ChromaH, 10.0'f32)
    applyBlockQuant(src.cr, dst.cr, ChromaW, ChromaH, 10.0'f32)

  of dkGaussianBlur:
    applyBoxBlur(src.y, dst.y, FrameW, FrameH, 1)
    applyBoxBlur(src.cb, dst.cb, ChromaW, ChromaH, 1)
    applyBoxBlur(src.cr, dst.cr, ChromaW, ChromaH, 1)

  of dkContrastDrift:
    for i in 0 ..< FramePixels:
      let v = (src.y[i] - 128.0'f32) * 0.82'f32 + 136.0'f32
      dst.y[i] = clamp255(v)
    for i in 0 ..< ChromaPixels:
      dst.cb[i] = clamp255((src.cb[i] - 128.0'f32) * 0.88'f32 + 131.0'f32)
      dst.cr[i] = clamp255((src.cr[i] - 128.0'f32) * 0.88'f32 + 125.0'f32)

  of dkAdditiveNoise:
    for i in 0 ..< FramePixels:
      let n = float32(int32(splitmix(rng) and 31'u64) - 15'i32) * 1.1'f32
      dst.y[i] = clamp255(src.y[i] + n)
    for i in 0 ..< ChromaPixels:
      let n1 = float32(int32(splitmix(rng) and 15'u64) - 7'i32) * 0.9'f32
      let n2 = float32(int32(splitmix(rng) and 15'u64) - 7'i32) * 0.9'f32
      dst.cb[i] = clamp255(src.cb[i] + n1)
      dst.cr[i] = clamp255(src.cr[i] + n2)

  of dkSevereArtifact:
    # Heavy 8x8 blocking + 2-pixel blur + ghost shift
    applyBlockQuant(src.y, dst.y, FrameW, FrameH, 36.0'f32)
    for y in 0 ..< FrameH:
      let row = y * FrameW
      for x in 0 ..< FrameW:
        let gx = if x >= 4: x - 4 else: 0
        let n = float32(int32(splitmix(rng) and 31'u64) - 15'i32) * 1.4'f32
        dst.y[row + x] = clamp255(0.72'f32 * dst.y[row + x] + 0.28'f32 * src.y[row + gx] + n)
    applyBoxBlur(src.cb, dst.cb, ChromaW, ChromaH, 2)
    applyBoxBlur(src.cr, dst.cr, ChromaW, ChromaH, 2)
