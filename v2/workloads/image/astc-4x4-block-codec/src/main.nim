## ASTC 4x4 BISE & Dual-Partition Texture Codec Benchmark Entry Point

import bise
import partitions
import codec

var
  gPartTable: PartitionTable4x4
  gSrcImg: array[TEX_W * TEX_H * 4, uint8]
  gAstcBuf: array[TOTAL_BLOCKS, AstcBlock]
  gDecImg: array[TEX_W * TEX_H * 4, uint8]

proc fnv1a64Update(h: uint64, b: uint8): uint64 {.inline.} =
  (h xor uint64(b)) * 1099511628211'u64

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc clampByte(v: int): uint8 {.inline.} =
  if v < 0: 0'u8 elif v > 255: 255'u8 else: uint8(v)

proc synthesizeTexture() =
  ## Generate a rich 64x64 RGBA8 texture exercising all ASTC block classes:
  ##   - Top-left quadrant: smooth metallic sky gradient + solid Void-Extent patches
  ##   - Top-right quadrant: crisp diagonal & radial dual-color edges (2-partition stress)
  ##   - Bottom-left quadrant: translucent alpha-blended colored glass tiles (RGBA CEM)
  ##   - Bottom-right quadrant: high-frequency striped & checker detail + specular ring
  for y in 0 ..< TEX_H:
    for x in 0 ..< TEX_W:
      var r, g, b: int
      var a = 255

      if x < 16 and y < 16:
        # Solid constant blocks (triggers Void-Extent)
        let bx = x shr 2
        let by = y shr 2
        r = 40 + bx * 50
        g = 90 + by * 40
        b = 180 - bx * 25
      elif x < 32 and y < 32:
        # Smooth multi-hue gradient (1-partition high-precision BISE)
        r = 30 + x * 6 + y * 2
        g = 60 + y * 5
        b = 220 - x * 4 + y * 2
      elif x >= 32 and y < 32:
        # Crisp dual-color diagonal & circular emblem (triggers 2-partition search!)
        let dx = x - 48
        let dy = y - 16
        let r2 = dx * dx + dy * dy
        if r2 < 85:
          r = 235 - (dx * 3)
          g = 175 + (dy * 2)
          b = 42
        elif (x + y) > 64:
          r = 212
          g = 56
          b = 78
        else:
          r = 28 + (x - 32) * 2
          g = 124 + y * 3
          b = 188
      elif x < 32 and y >= 32:
        # Translucent colored glass tiles with alpha gradient (triggers RGBA_DIRECT)
        let tx = (x shr 3) xor ((y - 32) shr 3)
        if (tx and 1) != 0:
          r = 230
          g = 120 + (x * 3)
          b = 64
          a = 110 + (y - 32) * 4
        else:
          r = 48
          g = 185
          b = 210 - (x * 2)
          a = 215 - (y - 32) * 3
      else:
        # High-frequency dual-color woven pattern + diagonal highlight
        let u = x - 32
        let v = y - 32
        let stripe = ((u * 2 + v) shr 2) and 1
        let cross = ((u - v * 2 + 128) shr 3) and 1
        if (stripe xor cross) != 0:
          r = 244 - u * 2
          g = 220 - v * 2
          b = 88 + u * 3
        else:
          r = 34 + v * 2
          g = 48 + u * 2
          b = 136 + v * 2

      let idx = (y * TEX_W + x) * 4
      gSrcImg[idx + 0] = clampByte(r)
      gSrcImg[idx + 1] = clampByte(g)
      gSrcImg[idx + 2] = clampByte(b)
      gSrcImg[idx + 3] = clampByte(a)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  # 1. Build full 1024-seed ASTC hash52 partition table (idempotent)
  buildPartitionTable(gPartTable)

  # 2. Synthesize 64x64 RGBA8 test texture
  synthesizeTexture()

  # 3. Encode all 256 4x4 blocks into 128-bit ASTC blocks
  var stats: CodecStats
  var blockIdx = 0
  for by in 0 ..< BLOCKS_Y:
    for bx in 0 ..< BLOCKS_X:
      var texels: BlockTexels
      for ty in 0 ..< 4:
        for tx in 0 ..< 4:
          let off = ((by * 4 + ty) * TEX_W + (bx * 4 + tx)) * 4
          let ti = ty * 4 + tx
          texels[ti][0] = gSrcImg[off + 0]
          texels[ti][1] = gSrcImg[off + 1]
          texels[ti][2] = gSrcImg[off + 2]
          texels[ti][3] = gSrcImg[off + 3]

      var encDecoded: BlockTexels
      encodeBlock4x4(texels, gPartTable, gAstcBuf[blockIdx], encDecoded, stats)
      inc blockIdx

  # 4. Decode all 256 128-bit ASTC blocks strictly from the compressed bitstream
  #    and verify exact round-trip reconstruction against the source texture
  var roundTripSse = 0'u64
  blockIdx = 0
  for by in 0 ..< BLOCKS_Y:
    for bx in 0 ..< BLOCKS_X:
      var decTexels: BlockTexels
      decodeBlock4x4(gAstcBuf[blockIdx], gPartTable, decTexels)
      for ty in 0 ..< 4:
        for tx in 0 ..< 4:
          let off = ((by * 4 + ty) * TEX_W + (bx * 4 + tx)) * 4
          let ti = ty * 4 + tx
          for c in 0 ..< 4:
            let dv = decTexels[ti][c]
            gDecImg[off + c] = dv
            let diff = int(dv) - int(gSrcImg[off + c])
            roundTripSse += uint64(diff * diff)
      inc blockIdx

  # 5. Fold compressed 128-bit ASTC bitstream, decoded RGBA8 image, and stats into FNV-1a64 digest
  var h = 14695981039346656037'u64
  for bi in 0 ..< TOTAL_BLOCKS:
    for k in 0 ..< 16:
      h = fnv1a64Update(h, gAstcBuf[bi][k])
  for i in 0 ..< gDecImg.len:
    h = fnv1a64Update(h, gDecImg[i])

  h = fnv1a64U64(h, uint64(gPartTable.uniqueCount))
  h = fnv1a64U64(h, uint64(stats.voidBlocks))
  h = fnv1a64U64(h, uint64(stats.part1Blocks))
  h = fnv1a64U64(h, uint64(stats.part2Blocks))
  h = fnv1a64U64(h, stats.totalSse)
  h = fnv1a64U64(h, roundTripSse)
  h
