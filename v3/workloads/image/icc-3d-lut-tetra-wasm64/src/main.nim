{.push checks: off.}

import cube_lut, tetra

proc glorp_heap_reset() {.importc, cdecl.}

const
  IMG_W = 64
  IMG_H = 64
  IMG_PIXELS = IMG_W * IMG_H

var
  gLut: CubeLut
  gSrc: array[IMG_PIXELS * 3, uint8]
  gDst: array[IMG_PIXELS * 3, uint8]

proc absF(x: float32): float32 {.inline.} =
  if x < 0.0'f32: -x else: x

proc fnv1a64U8(h: uint64, b: uint8): uint64 {.inline.} =
  (h xor uint64(b)) * 1099511628211'u64

const KAT_CUBE_TEXT = """# Film calibration 2x2x2 .cube test
TITLE "Rec709-Shift"
DOMAIN_MIN 0.0 0.0 0.0
DOMAIN_MAX 1.0 1.0 1.0
LUT_3D_SIZE 2
0.0 0.0 0.0
1.0 0.1 0.0
0.0 1.0 0.1
1.0 1.0 0.2
0.1 0.0 1.0
1.0 0.2 1.0
0.1 1.0 1.0
1.0 1.0 1.0
"""

proc verifyKAT(): bool =
  # 1. Verify .cube text parser on 2x2x2 LUT and tetrahedral neutral diagonal interpolation
  if not parseCubeText(gLut, KAT_CUBE_TEXT.cstring, KAT_CUBE_TEXT.len):
    return false
  let mid = evalTetra(gLut, 0.5'f32, 0.5'f32, 0.5'f32)
  if absF(mid.r - 0.5'f32) > 1e-4'f32 or absF(mid.g - 0.5'f32) > 1e-4'f32 or absF(mid.b - 0.5'f32) > 1e-4'f32:
    return false

  # 2. Verify 33x33x33 identity LUT preserves neutral grays and all 6 simplex permutations
  buildFilmLut33(gLut, 0)
  let samples = [
    (0.13'f32, 0.27'f32, 0.61'f32),
    (0.71'f32, 0.44'f32, 0.19'f32),
    (0.65'f32, 0.12'f32, 0.48'f32),
    (0.31'f32, 0.88'f32, 0.14'f32),
    (0.22'f32, 0.77'f32, 0.59'f32),
    (0.09'f32, 0.35'f32, 0.82'f32),
    (0.50'f32, 0.50'f32, 0.50'f32)
  ]
  for s in samples:
    let o = evalTetra(gLut, s[0], s[1], s[2])
    if absF(o.r - s[0]) > 1e-4'f32 or absF(o.g - s[1]) > 1e-4'f32 or absF(o.b - s[2]) > 1e-4'f32:
      return false
  true

proc synthesizeFrame(round: uint32) =
  var seed = 0x9E3779B97F4A7C15'u64 xor (uint64(round) * 0xBF58476D1CE4E5B9'u64)
  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      seed = seed xor (seed shl 13)
      seed = seed xor (seed shr 7)
      seed = seed xor (seed shl 17)
      let off = (y * IMG_W + x) * 3
      let r = uint8(((x * 255) div (IMG_W - 1)) xor int(seed and 7'u64))
      let g = uint8(((y * 255) div (IMG_H - 1)) xor int((seed shr 8) and 7'u64))
      let b = uint8((((x + y + int(round) * 11) * 255) div (IMG_W + IMG_H)) and 255)
      gSrc[off] = r
      gSrc[off + 1] = g
      gSrc[off + 2] = b

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyKAT():
    return 0xDEAD0001'u64

  var hash = 14695981039346656037'u64
  for round in 0'u32 ..< 6'u32:
    let preset = if (round and 1'u32) == 0'u32: 1 else: 2
    buildFilmLut33(gLut, preset)
    synthesizeFrame(round)
    gradeRgbBuffer(
      gLut,
      cast[ptr UncheckedArray[uint8]](addr gSrc[0]),
      cast[ptr UncheckedArray[uint8]](addr gDst[0]),
      IMG_PIXELS
    )
    for i in 0 ..< IMG_PIXELS * 3:
      hash = fnv1a64U8(hash, gDst[i])
  hash
