# DirectX BC7 (BPTC) Full 8-Mode Texture Encoder Benchmark Entry Point
import bc7_pca, bc7_bitstream, bc7_encoder

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

const
  IMG_W = 64
  IMG_H = 64
  BLOCKS_X = IMG_W div 4
  BLOCKS_Y = IMG_H div 4
  NUM_BLOCKS = BLOCKS_X * BLOCKS_Y # 256 4x4 blocks

var
  gSrcImg: array[IMG_W * IMG_H * 4, uint8]
  gDecImg: array[IMG_W * IMG_H * 4, uint8]
  gBc7Out: array[NUM_BLOCKS * 16, uint8]
  gModeHist: array[8, uint32]

proc clampU8(v: int32): uint8 {.inline.} =
  if v < 0: 0'u8
  elif v > 255: 255'u8
  else: uint8(v)

# Procedurally synthesize a diverse 64x64 RGBA8 GPU texture exercising all 8 BC7 modes:
#   Quadrant TL (0..31, 0..31): Smooth opaque PBR metallic gradients (favors Modes 1, 3, 6)
#   Quadrant TR (32..63, 0..31): High-contrast 3-color geometric decals (favors Modes 0, 2)
#   Quadrant BL (0..31, 32..63): Semi-transparent alpha-blended UI/foliage (favors Modes 4, 5, 7)
#   Quadrant BR (32..63, 32..63): Specular channel-uncorrelated normal/roughness (favors Modes 4, 5)
proc generateTexture() =
  var rng = 0x9E3779B9'u32
  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      rng = rng * 1664525'u32 + 1013904223'u32
      let jitter = int32((rng shr 24) and 7'u32) - 3'i32
      let idx = (y * IMG_W + x) * 4

      if y < 32 and x < 32:
        # Smooth metallic diagonal gradient (opaque)
        let r = clampU8(x * 7 + y * 2 + jitter)
        let g = clampU8(40 + x * 4 + y * 5 - jitter)
        let b = clampU8(220 - x * 5 + y * 2)
        gSrcImg[idx + 0] = r
        gSrcImg[idx + 1] = g
        gSrcImg[idx + 2] = b
        gSrcImg[idx + 3] = 255'u8
      elif y < 32 and x >= 32:
        # Sharp 3-band geometric stripes & checkerboard corners (opaque)
        let lx = x - 32
        let ly = y
        let band = (lx + ly * 2) mod 9
        if band < 3:
          gSrcImg[idx + 0] = clampU8(230 + jitter)
          gSrcImg[idx + 1] = clampU8(48 + lx * 2)
          gSrcImg[idx + 2] = clampU8(32 + ly)
        elif band < 6:
          gSrcImg[idx + 0] = clampU8(24 + ly)
          gSrcImg[idx + 1] = clampU8(210 - lx)
          gSrcImg[idx + 2] = clampU8(64 + jitter)
        else:
          gSrcImg[idx + 0] = clampU8(36 + jitter)
          gSrcImg[idx + 1] = clampU8(72 + ly * 2)
          gSrcImg[idx + 2] = clampU8(235 - lx)
        gSrcImg[idx + 3] = 255'u8
      elif y >= 32 and x < 32:
        # Alpha-cutout foliage / soft anti-aliased edges (varying alpha)
        let lx = x - 16
        let ly = y - 48
        let r2 = lx * lx + ly * ly
        let inside = (r2 < 160) or (((x xor y) and 3) == 0)
        gSrcImg[idx + 0] = clampU8(50 + x * 5)
        gSrcImg[idx + 1] = clampU8(180 - (y - 32) * 3 + jitter)
        gSrcImg[idx + 2] = clampU8(90 + ((x * 7) and 63))
        gSrcImg[idx + 3] = if inside: clampU8(245 - (r2 shr 2)) else: clampU8(20 + ((x + y) and 31))
      else:
        # Uncorrelated specular channel (independent R vs G/B/A gradients -> Modes 4/5 rotation)
        let lx = x - 32
        let ly = y - 32
        gSrcImg[idx + 0] = clampU8(((lx * 19 + ly * 7) and 255))
        gSrcImg[idx + 1] = clampU8(128 + ((ly - 16) * 6))
        gSrcImg[idx + 2] = clampU8(128 - ((lx - 16) * 6))
        gSrcImg[idx + 3] = clampU8(32 + lx * 6 + jitter)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  generateTexture()
  for m in 0 ..< 8:
    gModeHist[m] = 0'u32

  var totalPredSsd = 0'u64
  var totalDecSsd = 0'u64

  for by in 0 ..< BLOCKS_Y:
    for bx in 0 ..< BLOCKS_X:
      var blk: Block64
      for py in 0 ..< 4:
        for px in 0 ..< 4:
          let sIdx = ((by * 4 + py) * IMG_W + (bx * 4 + px)) * 4
          let dIdx = (py * 4 + px) * 4
          blk[dIdx + 0] = gSrcImg[sIdx + 0]
          blk[dIdx + 1] = gSrcImg[sIdx + 1]
          blk[dIdx + 2] = gSrcImg[sIdx + 2]
          blk[dIdx + 3] = gSrcImg[sIdx + 3]

      let enc = encodeBc7Block(blk)
      let bIdx = by * BLOCKS_X + bx
      for k in 0 ..< 16:
        gBc7Out[bIdx * 16 + k] = enc.blockBytes[k]
      gModeHist[enc.mode] += 1'u32
      totalPredSsd += uint64(enc.err)

      # Decode every encoded 128-bit BC7 block back to 4x4 RGBA8 & verify exact FMA SSD!
      var decBlk: Block64
      decodeBc7Block(enc.blockBytes, decBlk)
      let decErr = bc7_block_ssd_fma(addr blk[0], addr decBlk[0])
      if decErr != enc.err:
        # Encoder predicted SSD MUST match true spec-decoded SSD bit-for-bit!
        wasmTrap()
      totalDecSsd += uint64(decErr)

      for py in 0 ..< 4:
        for px in 0 ..< 4:
          let sIdx = ((by * 4 + py) * IMG_W + (bx * 4 + px)) * 4
          let dIdx = (py * 4 + px) * 4
          gDecImg[sIdx + 0] = decBlk[dIdx + 0]
          gDecImg[sIdx + 1] = decBlk[dIdx + 1]
          gDecImg[sIdx + 2] = decBlk[dIdx + 2]
          gDecImg[sIdx + 3] = decBlk[dIdx + 3]

  let hBc7 = XXH64(addr gBc7Out[0], csize_t(sizeof(gBc7Out)), 0xBC700001'u64)
  let hDec = XXH64(addr gDecImg[0], csize_t(sizeof(gDecImg)), hBc7)
  let hHist = XXH64(addr gModeHist[0], csize_t(sizeof(gModeHist)), hDec xor totalDecSsd)
  return hHist xor (totalPredSsd shl 17)
