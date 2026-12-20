{.push checks: off.}

import bitmap, dither

proc glorp_heap_reset() {.importc, cdecl.}

const
  IMG_W = 128
  IMG_H = 128
  IMG_PIXELS = IMG_W * IMG_H

var
  gGray: array[IMG_PIXELS, uint8]
  gBmFS: BilevelBitmap
  gBmAtk: BilevelBitmap

proc verifyKAT(): bool =
  let kw = 64
  let kh = 64
  let kn = kw * kh
  let gp = cast[ptr UncheckedArray[uint8]](addr gGray[0])

  # 1. Pure black (0) -> 0 white bits; Pure white (255) -> kn white bits
  for i in 0 ..< kn: gGray[i] = 0'u8
  ditherFloydSteinberg(gp, kw, kh, gBmFS)
  if countOnPixels(gBmFS) != 0: return false

  for i in 0 ..< kn: gGray[i] = 255'u8
  ditherAtkinson(gp, kw, kh, gBmAtk)
  if countOnPixels(gBmAtk) != kn: return false

  # 2. 25% gray (64): Floyd-Steinberg conserves average tone (~1024 +/- 120)
  for i in 0 ..< kn: gGray[i] = 64'u8
  ditherFloydSteinberg(gp, kw, kh, gBmFS)
  let c25 = countOnPixels(gBmFS)
  if c25 < 900 or c25 > 1160: return false

  # 3. 50% gray (128): Atkinson produces balanced ~50% halftone (~2048 +/- 150)
  for i in 0 ..< kn: gGray[i] = 128'u8
  ditherAtkinson(gp, kw, kh, gBmAtk)
  let c50 = countOnPixels(gBmAtk)
  if c50 < 1900 or c50 > 2200: return false
  true

proc synthesizeGrayScene(round: uint32) =
  var seed = 0x9E3779B97F4A7C15'u64 xor (uint64(round) * 0xBF58476D1CE4E5B9'u64)
  for y in 0 ..< IMG_H:
    let dy = y - 64
    for x in 0 ..< IMG_W:
      seed = seed xor (seed shl 13)
      seed = seed xor (seed shr 7)
      seed = seed xor (seed shl 17)
      let dx = x - 64
      let r2 = dx * dx + dy * dy
      var lum = 0
      case round and 3'u32
      of 0'u32:
        # Smooth radial vignette + horizontal ramp
        lum = ((x * 180) div (IMG_W - 1)) + ((r2 * 75) div (64 * 64 + 1))
      of 1'u32:
        # Concentric chirp / zone plate rings
        let phase = (r2 * (int(round) + 1)) shr 5
        lum = 128 + ((phase and 63) - 32) * 3
      of 2'u32:
        # Diagonal wedges + halftone step bands
        let band = (y div 16) * 32
        lum = (band + ((x * 160) div IMG_W)) and 255
      else:
        # Soft checkerboard modulated with noise
        let base = if ((x div 16) + (y div 16)) mod 2 == 0: 72 else: 184
        lum = base + int(seed and 31'u64) - 16
      if lum < 0: lum = 0
      if lum > 255: lum = 255
      gGray[y * IMG_W + x] = uint8(lum)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyKAT():
    return 0xDEAD0001'u64

  var hash = 14695981039346656037'u64
  let gp = cast[ptr UncheckedArray[uint8]](addr gGray[0])

  for round in 0'u32 ..< 6'u32:
    synthesizeGrayScene(round)
    ditherFloydSteinberg(gp, IMG_W, IMG_H, gBmFS)
    ditherAtkinson(gp, IMG_W, IMG_H, gBmAtk)
    hash = hashBitmap(gBmFS, hash)
    hash = (hash xor uint64(countOnPixels(gBmFS))) * 1099511628211'u64
    hash = hashBitmap(gBmAtk, hash)
    hash = (hash xor uint64(countOnPixels(gBmAtk))) * 1099511628211'u64

  hash
