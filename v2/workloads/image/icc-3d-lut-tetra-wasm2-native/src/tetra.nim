{.push checks: off.}

import cube_lut

proc clampF(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo
  elif x > hi: hi
  else: x

proc lutAt(lut: CubeLut, r, g, b: int): RgbF {.inline.} =
  let d = lut.dim
  lut.table[(b * d + g) * d + r]

proc blend4(c0, c1, c2, c3: RgbF, w0, w1, w2, w3: float32): RgbF {.inline.} =
  RgbF(
    r: c0.r * w0 + c1.r * w1 + c2.r * w2 + c3.r * w3,
    g: c0.g * w0 + c1.g * w1 + c2.g * w2 + c3.g * w3,
    b: c0.b * w0 + c1.b * w1 + c2.b * w2 + c3.b * w3
  )

# Performs 6-tetrahedra simplex barycentric interpolation on a 3D RGB LUT.
proc evalTetra*(lut: CubeLut, rIn, gIn, bIn: float32): RgbF =
  let spanR = lut.domainMax.r - lut.domainMin.r
  let spanG = lut.domainMax.g - lut.domainMin.g
  let spanB = lut.domainMax.b - lut.domainMin.b

  let rn = clampF((rIn - lut.domainMin.r) / spanR, 0.0'f32, 1.0'f32)
  let gn = clampF((gIn - lut.domainMin.g) / spanG, 0.0'f32, 1.0'f32)
  let bn = clampF((bIn - lut.domainMin.b) / spanB, 0.0'f32, 1.0'f32)

  let maxIdx = lut.dim - 2
  let scale = float32(lut.dim - 1)
  let rf = rn * scale
  let gf = gn * scale
  let bf = bn * scale

  var ri = int(rf)
  var gi = int(gf)
  var bi = int(bf)
  if ri > maxIdx: ri = maxIdx
  if gi > maxIdx: gi = maxIdx
  if bi > maxIdx: bi = maxIdx

  let fr = rf - float32(ri)
  let fg = gf - float32(gi)
  let fb = bf - float32(bi)

  let c000 = lutAt(lut, ri, gi, bi)
  let c111 = lutAt(lut, ri + 1, gi + 1, bi + 1)

  if fr >= fg:
    if fg >= fb:
      # Tetra 1: fr >= fg >= fb
      let c1 = lutAt(lut, ri + 1, gi, bi)
      let c2 = lutAt(lut, ri + 1, gi + 1, bi)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fr, fr - fg, fg - fb, fb)
    elif fr >= fb:
      # Tetra 2: fr >= fb > fg
      let c1 = lutAt(lut, ri + 1, gi, bi)
      let c2 = lutAt(lut, ri + 1, gi, bi + 1)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fr, fr - fb, fb - fg, fg)
    else:
      # Tetra 3: fb > fr >= fg
      let c1 = lutAt(lut, ri, gi, bi + 1)
      let c2 = lutAt(lut, ri + 1, gi, bi + 1)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fb, fb - fr, fr - fg, fg)
  else:
    if fb > fg:
      # Tetra 4: fb > fg > fr
      let c1 = lutAt(lut, ri, gi, bi + 1)
      let c2 = lutAt(lut, ri, gi + 1, bi + 1)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fb, fb - fg, fg - fr, fr)
    elif fb > fr:
      # Tetra 5: fg >= fb > fr
      let c1 = lutAt(lut, ri, gi + 1, bi)
      let c2 = lutAt(lut, ri, gi + 1, bi + 1)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fg, fg - fb, fb - fr, fr)
    else:
      # Tetra 6: fg > fr >= fb
      let c1 = lutAt(lut, ri, gi + 1, bi)
      let c2 = lutAt(lut, ri + 1, gi + 1, bi)
      return blend4(c000, c1, c2, c111, 1.0'f32 - fg, fg - fr, fr - fb, fb)

proc toU8(x: float32): uint8 {.inline.} =
  let v = clampF(x * 255.0'f32 + 0.5'f32, 0.0'f32, 255.0'f32)
  uint8(int(v))

proc gradeRgbBuffer*(lut: CubeLut, src, dst: ptr UncheckedArray[uint8], numPixels: int) =
  let inv255 = 1.0'f32 / 255.0'f32
  for i in 0 ..< numPixels:
    let off = i * 3
    let r = float32(src[off]) * inv255
    let g = float32(src[off + 1]) * inv255
    let b = float32(src[off + 2]) * inv255
    let graded = evalTetra(lut, r, g, b)
    dst[off] = toU8(graded.r)
    dst[off + 1] = toU8(graded.g)
    dst[off + 2] = toU8(graded.b)
