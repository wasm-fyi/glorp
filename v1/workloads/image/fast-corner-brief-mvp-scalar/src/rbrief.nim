{.push checks: off.}

import fast9

type
  BriefDesc* = array[8, uint32] # 256-bit binary descriptor
  TestPair* = object
    x1*, y1*, x2*, y2*: int8

var
  gPatternInit*: bool = false
  gBriefPairs*: array[256, TestPair]

proc fastSqrt*(x: float32): float32 {.inline.} =
  if x <= 0.0'f32: return 0.0'f32
  let bits = cast[uint32](x)
  let guessBits = 0x1FBD1DF5'u32 + (bits shr 1)
  var g = cast[float32](guessBits)
  for _ in 0 ..< 4:
    g = 0.5'f32 * (g + x / g)
  g

# Separable 5x5 Gaussian smoothing [1, 4, 6, 4, 1]/16 written for clang SIMD128 vectorization
proc gaussianBlur5x5*(
  src: ptr array[ImgSize, uint8],
  tmp: ptr array[ImgSize, uint16],
  dst: ptr array[ImgSize, uint8]
) =
  # Horizontal pass
  for y in 0 ..< ImgH:
    let rb = y * ImgW
    for x in 0 ..< ImgW:
      let xm2 = if x >= 2: x - 2 else: 0
      let xm1 = if x >= 1: x - 1 else: 0
      let xp1 = if x + 1 < ImgW: x + 1 else: ImgW - 1
      let xp2 = if x + 2 < ImgW: x + 2 else: ImgW - 1
      let s = uint16(src[rb + xm2]) +
              4'u16 * uint16(src[rb + xm1]) +
              6'u16 * uint16(src[rb + x]) +
              4'u16 * uint16(src[rb + xp1]) +
              uint16(src[rb + xp2])
      tmp[rb + x] = s

  # Vertical pass (4 pixels per step to encourage SIMD128 vectorization)
  for y in 0 ..< ImgH:
    let ym2 = (if y >= 2: y - 2 else: 0) * ImgW
    let ym1 = (if y >= 1: y - 1 else: 0) * ImgW
    let y0  = y * ImgW
    let yp1 = (if y + 1 < ImgH: y + 1 else: ImgH - 1) * ImgW
    let yp2 = (if y + 2 < ImgH: y + 2 else: ImgH - 1) * ImgW
    var x = 0
    while x + 4 <= ImgW:
      for lane in 0 ..< 4:
        let xx = x + lane
        let v = uint32(tmp[ym2 + xx]) +
                4'u32 * uint32(tmp[ym1 + xx]) +
                6'u32 * uint32(tmp[y0 + xx]) +
                4'u32 * uint32(tmp[yp1 + xx]) +
                uint32(tmp[yp2 + xx])
        dst[y0 + xx] = uint8((v + 128'u32) shr 8)
      x += 4

proc initBriefPattern*() =
  if gPatternInit: return
  var rng: uint64 = 0xD2B74407B1CE6E93'u64
  for i in 0 ..< 256:
    var coords: array[4, int8]
    for c in 0 ..< 4:
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      # Pseudo-Gaussian average of 2 uniforms in [-9..9]
      let u1 = int32((rng shr 32) mod 11'u64) - 5
      let u2 = int32((rng shr 48) mod 10'u64) - 4
      coords[c] = int8(u1 + u2)
    if coords[0] == coords[2] and coords[1] == coords[3]:
      coords[2] = if coords[2] < 6: coords[2] + 3 else: coords[2] - 3
    gBriefPairs[i] = TestPair(x1: coords[0], y1: coords[1], x2: coords[2], y2: coords[3])
  gPatternInit = true

# Computes intensity-centroid orientation (cos, sin) over circular patch radius 12
proc computeCentroidOrientation*(smooth: ptr array[ImgSize, uint8], kp: var Keypoint) =
  let cx = int32(kp.x)
  let cy = int32(kp.y)
  var m10: int32 = 0
  var m01: int32 = 0
  for dy in -12 .. 12:
    let rb = (cy + dy) * ImgW
    for dx in -12 .. 12:
      if dx * dx + dy * dy <= 144:
        let v = int32(smooth[rb + cx + dx])
        m10 += int32(dx) * v
        m01 += int32(dy) * v
  let fm10 = float32(m10)
  let fm01 = float32(m01)
  let norm = fastSqrt(fm10 * fm10 + fm01 * fm01)
  if norm > 1.0'f32:
    kp.angleCos = fm10 / norm
    kp.angleSin = fm01 / norm
  else:
    kp.angleCos = 1.0'f32
    kp.angleSin = 0.0'f32

proc roundI32(v: float32): int32 {.inline.} =
  if v >= 0.0'f32: int32(v + 0.5'f32) else: int32(v - 0.5'f32)

proc extractRBrief*(
  smooth: ptr array[ImgSize, uint8],
  kp: Keypoint,
  desc: var BriefDesc
) =
  let cx = int32(kp.x)
  let cy = int32(kp.y)
  let ca = kp.angleCos
  let sa = kp.angleSin

  for w in 0 ..< 8:
    desc[w] = 0'u32

  for i in 0 ..< 256:
    let p = gBriefPairs[i]
    let fx1 = float32(p.x1)
    let fy1 = float32(p.y1)
    let fx2 = float32(p.x2)
    let fy2 = float32(p.y2)

    let rx1 = cx + roundI32(fx1 * ca - fy1 * sa)
    let ry1 = cy + roundI32(fx1 * sa + fy1 * ca)
    let rx2 = cx + roundI32(fx2 * ca - fy2 * sa)
    let ry2 = cy + roundI32(fx2 * sa + fy2 * ca)

    let v1 = smooth[ry1 * ImgW + rx1]
    let v2 = smooth[ry2 * ImgW + rx2]
    if v1 < v2:
      desc[i shr 5] = desc[i shr 5] or (1'u32 shl uint32(i and 31))

proc popcount32(x: uint32): int32 {.inline.} =
  var v = x
  v = v - ((v shr 1) and 0x55555555'u32)
  v = (v and 0x33333333'u32) + ((v shr 2) and 0x33333333'u32)
  v = (v + (v shr 4)) and 0x0F0F0F0F'u32
  int32((v * 0x01010101'u32) shr 24)

proc hammingDistance*(a, b: BriefDesc): int32 {.inline.} =
  var d: int32 = 0
  for w in 0 ..< 8:
    d += popcount32(a[w] xor b[w])
  d
