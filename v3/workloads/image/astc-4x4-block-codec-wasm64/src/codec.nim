## ASTC 4x4 Full Block Encoder & Decoder
## Implements:
##   - Void-Extent (solid constant-color) 128-bit ASTC blocks
##   - 1-Partition 4x4 weight grid across BISE trit/quint/bit weight ranges & 3 CEMs
##   - 2-Partition 4x4 weight grid searching top candidates from the 1024-seed hash52 table
##   - Exact 128-bit ASTC bitstream packing (forward endpoints + reverse BISE weights)
##   - Spec-compliant 128-bit ASTC block decoder + SIMD128 block SSE & interpolation

import bise
import partitions
import endpoints

proc astcBlockRgbaSseSimd(orig: ptr uint8, dec: ptr uint8): uint32 {.importc: "astc_block_rgba_sse_simd", cdecl.}
proc astcInterpBlockSimd(weights16: ptr uint8, e0: ptr uint8, e1: ptr uint8, dst64: ptr uint8) {.importc: "astc_interp_block_simd", cdecl.}

const
  TEX_W* = 64
  TEX_H* = 64
  BLOCKS_X* = TEX_W div 4
  BLOCKS_Y* = TEX_H div 4
  TOTAL_BLOCKS* = BLOCKS_X * BLOCKS_Y # 256 4x4 blocks

type
  WeightModeSpec = object
    quant: QuantMethod
    rField: uint32 # 3-bit R = (R2<<2 | R1<<1 | R0), H=0 or H=1
    hBit: uint32

  CodecStats* = object
    voidBlocks*: uint32
    part1Blocks*: uint32
    part2Blocks*: uint32
    totalSse*: uint64

# Official ASTC block mode encodings for 4x4 weight grid (W=4, H=4 -> A=2, B=2)
# Mode layout for 11-bit block mode (Table C.2.8 row 0: bits [1:0]=00, [3:2]=B=2, [6:5]=A=2,
#   [4]=R0, [1:0] or [3:2] -> using standard non-dual-plane 4x4 grid encoding):
#   Spec row: [10]=0 (D=0), [9]=H, [8:7]=B=2 (10b), [6:5]=A=2 (10b), [4]=R0, [3:2]=00, [1:0]=R2:R1
#   Wait: let's encode exact spec row: bits [3:2]=00, [1:0]=R1:R0 -> no, Table C.2.8:
#   Row 1: [10]=D, [9]=H, [8:7]=B(2b), [6:5]=A(2b), [4]=R0, [3:2]=00, [1:0]=R2:R1 -> W = B+4 (4..7), H = A+2 (2..5)
#   With W=4 => B=0 (00b), H=4 => A=2 (10b)! Let's double check:
#     D=0, H=hBit, B=0 (W=4), A=2 (H=4), R0 = rField & 1, [3:2] = 00, [1:0] = (rField >> 1) & 3 (R2:R1 != 00 -> rField in 2..7!)
#   R mapping (H=0): R=2->qRange2, R=3->qRange3, R=4->qRange4, R=5->qRange5, R=6->qRange6, R=7->qRange8
#   R mapping (H=1): R=2->qRange10, R=3->qRange12, R=4->qRange16, R=5->qRange20, R=6->qRange24, R=7->qRange32
const WeightModes1P: array[6, WeightModeSpec] = [
  WeightModeSpec(quant: qRange6,  rField: 6'u32, hBit: 0'u32), # 1 trit + 1 bit  (42 bits)
  WeightModeSpec(quant: qRange8,  rField: 7'u32, hBit: 0'u32), # 3 bits          (48 bits)
  WeightModeSpec(quant: qRange10, rField: 2'u32, hBit: 1'u32), # 1 quint + 1 bit (54 bits)
  WeightModeSpec(quant: qRange12, rField: 3'u32, hBit: 1'u32), # 1 trit + 2 bits (58 bits)
  WeightModeSpec(quant: qRange16, rField: 4'u32, hBit: 1'u32), # 4 bits          (64 bits)
  WeightModeSpec(quant: qRange20, rField: 5'u32, hBit: 1'u32), # 1 quint + 2 bits(70 bits)
]

const WeightModes2P: array[4, WeightModeSpec] = [
  WeightModeSpec(quant: qRange5,  rField: 5'u32, hBit: 0'u32), # 1 quint         (38 bits)
  WeightModeSpec(quant: qRange6,  rField: 6'u32, hBit: 0'u32), # 1 trit + 1 bit  (42 bits)
  WeightModeSpec(quant: qRange8,  rField: 7'u32, hBit: 0'u32), # 3 bits          (48 bits)
  WeightModeSpec(quant: qRange10, rField: 2'u32, hBit: 1'u32), # 1 quint + 1 bit (54 bits)
]

proc encodeBlockMode4x4(rField: uint32, hBit: uint32): uint32 {.inline.} =
  ## Exact ASTC 11-bit block mode for 4x4 weight grid (W=B+4=4 => B=0, H=A+2=4 => A=2, D=0).
  let r0 = rField and 1'u32
  let r21 = (rField shr 1) and 3'u32
  result = (hBit shl 9) or (0'u32 shl 7) or (2'u32 shl 5) or (r0 shl 4) or r21

proc decodeWeightQuantFromBlockMode(mode: uint32): QuantMethod {.inline.} =
  let hBit = (mode shr 9) and 1'u32
  let r0 = (mode shr 4) and 1'u32
  let r21 = mode and 3'u32
  let rField = (r21 shl 1) or r0
  if hBit == 0'u32:
    case rField
    of 2'u32: qRange2
    of 3'u32: qRange3
    of 4'u32: qRange4
    of 5'u32: qRange5
    of 6'u32: qRange6
    of 7'u32: qRange8
    else:     qRange8
  else:
    case rField
    of 2'u32: qRange10
    of 3'u32: qRange12
    of 4'u32: qRange16
    of 5'u32: qRange20
    of 6'u32: qRange24
    of 7'u32: qRange32
    else:     qRange16

proc isVoidExtentBlock(blk: AstcBlock): bool {.inline.} =
  ## ASTC Void-Extent block has bits [8:0] == 0x1FC (0b1_1111_1100).
  (readBitsFwd(blk, 0, 9) == 0x1FC'u32)

proc packVoidExtent(rgba: array[4, uint8]): AstcBlock =
  ## Pack exact ASTC LDR Void-Extent block (128 bits).
  for i in 0 ..< 16: result[i] = 0'u8
  # Bits [8:0] = 0x1FC, bit 9 = 0 (LDR), bits [11:10] = 11 (reserved=1) -> 0xDFC
  writeBitsFwd(result, 0, 12, 0xDFC'u32)
  # Void-extent coordinates [63:12] = all 1s (no extent optimization)
  writeBitsFwd(result, 12, 26, 0x3FF_FFFF'u32)
  writeBitsFwd(result, 38, 26, 0x3FF_FFFF'u32)
  # 16-bit UNORM RGBA at bits [64..127] (replicate 8-bit channel c -> (c << 8) | c)
  for c in 0 ..< 4:
    let u16 = (uint32(rgba[c]) shl 8) or uint32(rgba[c])
    writeBitsFwd(result, 64 + c * 16, 16, u16)

proc packAstcBlock(
  partCount: int,
  partSeed: int,
  cem: int,
  wMode: WeightModeSpec,
  colorQuant: QuantMethod,
  encodedInts: openArray[uint8],
  intCount: int,
  weights: array[16, uint8]
): AstcBlock =
  for i in 0 ..< 16: result[i] = 0'u8
  let mode11 = encodeBlockMode4x4(wMode.rField, wMode.hBit)
  writeBitsFwd(result, 0, 11, mode11)
  writeBitsFwd(result, 11, 2, uint32(partCount - 1))

  var bitCursor: int
  if partCount == 1:
    writeBitsFwd(result, 13, 4, uint32(cem))
    bitCursor = 17
  else:
    writeBitsFwd(result, 13, 10, uint32(partSeed))
    # Shared CEM across both partitions: bits [23:24] = 00 (same CEM), [25:28] = cem (4 bits)
    writeBitsFwd(result, 23, 2, 0'u32)
    writeBitsFwd(result, 25, 4, uint32(cem))
    bitCursor = 29

  # Forward BISE color endpoint integers
  biseEncode(result, bitCursor, encodedInts, intCount, colorQuant, false)

  # Reverse BISE 4x4 weight grid starting at bit 127 downwards
  biseEncode(result, 0, weights, 16, wMode.quant, true)

proc decodeBlock4x4*(blk: AstcBlock, tbl: PartitionTable4x4, dst: var BlockTexels) =
  ## Full ASTC 4x4 128-bit block decoder.
  if isVoidExtentBlock(blk):
    var rgba: array[4, uint8]
    for c in 0 ..< 4:
      rgba[c] = uint8(readBitsFwd(blk, 64 + c * 16 + 8, 8))
    for i in 0 ..< 16:
      dst[i] = rgba
    return

  let mode11 = readBitsFwd(blk, 0, 11)
  let wQuant = decodeWeightQuantFromBlockMode(mode11)
  let partCount = int(readBitsFwd(blk, 11, 2)) + 1

  var partSeed = 0
  var cem = 0
  var colorBitStart = 0
  if partCount == 1:
    cem = int(readBitsFwd(blk, 13, 4))
    colorBitStart = 17
  else:
    partSeed = int(readBitsFwd(blk, 13, 10))
    cem = int(readBitsFwd(blk, 25, 4))
    colorBitStart = 29

  let wBits = biseBitCount(16, wQuant)
  let availColorBits = 128 - colorBitStart - wBits
  let intsPerPart = cemIntCount(cem)
  let totalInts = intsPerPart * partCount
  let colorQuant = maxColorQuantForBits(totalInts, availColorBits)

  # Decode BISE color endpoints (forward bitstream)
  var rawInts: array[16, uint8]
  biseDecode(blk, colorBitStart, rawInts, totalInts, colorQuant, false)

  # Decode BISE 4x4 weights (reverse bitstream from bit 127)
  var qWeights: array[16, uint8]
  biseDecode(blk, 0, qWeights, 16, wQuant, true)

  var uWeights: array[16, uint8]
  for i in 0 ..< 16:
    uWeights[i] = unquantizeWeight(qWeights[i], wQuant)

  if partCount == 1:
    let ep = decodeColorEndpoints(cem, rawInts, 0, colorQuant)
    astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep.e0[0], unsafeAddr ep.e1[0], addr dst[0][0])
  else:
    let ep0 = decodeColorEndpoints(cem, rawInts, 0, colorQuant)
    let ep1 = decodeColorEndpoints(cem, rawInts, intsPerPart, colorQuant)
    let mask = tbl.mask2[partSeed]
    var tmp0, tmp1: BlockTexels
    astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep0.e0[0], unsafeAddr ep0.e1[0], addr tmp0[0][0])
    astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep1.e0[0], unsafeAddr ep1.e1[0], addr tmp1[0][0])
    for i in 0 ..< 16:
      if ((mask shr i) and 1'u16) == 0'u16:
        dst[i] = tmp0[i]
      else:
        dst[i] = tmp1[i]

proc encodeBlock4x4*(
  texels: BlockTexels,
  tbl: PartitionTable4x4,
  outBlock: var AstcBlock,
  outDecoded: var BlockTexels,
  stats: var CodecStats
) =
  ## Full ASTC 4x4 encoder evaluating Void-Extent, 1-partition multi-mode BISE,
  ## and 2-partition 1024-seed search, choosing the lowest RGBA squared error block.

  # 1. Check for constant solid block -> Void-Extent (zero error!)
  var isConst = true
  var hasAlpha = false
  let first = texels[0]
  for i in 0 ..< 16:
    if texels[i][3] != 255'u8:
      hasAlpha = true
    if texels[i][0] != first[0] or texels[i][1] != first[1] or
       texels[i][2] != first[2] or texels[i][3] != first[3]:
      isConst = false
  if isConst:
    outBlock = packVoidExtent(first)
    for i in 0 ..< 16: outDecoded[i] = first
    inc stats.voidBlocks
    return

  var bestErr = 0xFFFF_FFFF'u32
  var bestPartCount = 1
  var candBlock: AstcBlock
  var candDec: BlockTexels

  # 2. Evaluate 1-Partition candidates across BISE weight ranges & CEMs
  var cems1P: array[2, int]
  let nCems1P = if hasAlpha:
    cems1P = [CEM_LDR_RGBA_DIRECT, CEM_LDR_RGBA_DIRECT]
    1
  else:
    cems1P = [CEM_LDR_RGB_BASE_SCALE, CEM_LDR_RGB_DIRECT]
    2

  for ci in 0 ..< nCems1P:
    let cem = cems1P[ci]
    let intCnt = cemIntCount(cem)
    for wi in 0 ..< WeightModes1P.len:
      let wm = WeightModes1P[wi]
      let wBits = biseBitCount(16, wm.quant)
      let availColorBits = 128 - 17 - wBits
      if availColorBits < biseBitCount(intCnt, qRange6):
        continue
      let colorQuant = maxColorQuantForBits(intCnt, availColorBits)

      var encInts: array[16, uint8]
      var weights: array[16, uint8]
      let ep = fitPartitionEndpoints(texels, 0'u16, 0, cem, wm.quant, colorQuant, encInts, 0, weights)

      var uWeights: array[16, uint8]
      for i in 0 ..< 16:
        uWeights[i] = unquantizeWeight(weights[i], wm.quant)
      astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep.e0[0], unsafeAddr ep.e1[0], addr candDec[0][0])

      let err = astcBlockRgbaSseSimd(unsafeAddr texels[0][0], addr candDec[0][0])
      if err < bestErr:
        bestErr = err
        bestPartCount = 1
        candBlock = packAstcBlock(1, 0, cem, wm, colorQuant, encInts, intCnt, weights)
        outBlock = candBlock
        outDecoded = candDec

  # 3. If 1-partition error is non-trivial, search 2-Partition candidates from 1024-seed table!
  if bestErr > 256'u32:
    var topSeeds: array[8, uint16]
    let nSeeds = rankTop2Partitions(tbl, texels, topSeeds)

    # Try RGB_BASE_SCALE + RGB_DIRECT (or RGBA_DIRECT if translucent)
    var cems2P: array[2, int]
    let nCems2P = if hasAlpha:
      cems2P = [CEM_LDR_RGBA_DIRECT, CEM_LDR_RGBA_DIRECT]
      1
    else:
      cems2P = [CEM_LDR_RGB_BASE_SCALE, CEM_LDR_RGB_DIRECT]
      2

    for si in 0 ..< nSeeds:
      let seed = int(topSeeds[si])
      let mask = tbl.mask2[seed]

      for ci in 0 ..< nCems2P:
        let cem = cems2P[ci]
        let ip = cemIntCount(cem)
        let ti = ip * 2

        for wi in 0 ..< WeightModes2P.len:
          let wm = WeightModes2P[wi]
          let wBits = biseBitCount(16, wm.quant)
          let availColorBits = 128 - 29 - wBits
          if availColorBits < biseBitCount(ti, qRange6):
            continue
          let colorQuant = maxColorQuantForBits(ti, availColorBits)

          var encInts: array[16, uint8]
          var weights: array[16, uint8]
          let ep0 = fitPartitionEndpoints(texels, mask, 0, cem, wm.quant, colorQuant, encInts, 0, weights)
          let ep1 = fitPartitionEndpoints(texels, mask, 1, cem, wm.quant, colorQuant, encInts, ip, weights)

          var uWeights: array[16, uint8]
          for i in 0 ..< 16:
            uWeights[i] = unquantizeWeight(weights[i], wm.quant)

          var tmp0, tmp1: BlockTexels
          astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep0.e0[0], unsafeAddr ep0.e1[0], addr tmp0[0][0])
          astcInterpBlockSimd(addr uWeights[0], unsafeAddr ep1.e0[0], unsafeAddr ep1.e1[0], addr tmp1[0][0])
          for i in 0 ..< 16:
            if ((mask shr i) and 1'u16) == 0'u16:
              candDec[i] = tmp0[i]
            else:
              candDec[i] = tmp1[i]

          let err = astcBlockRgbaSseSimd(unsafeAddr texels[0][0], addr candDec[0][0])
          if err < bestErr:
            bestErr = err
            bestPartCount = 2
            candBlock = packAstcBlock(2, seed, cem, wm, colorQuant, encInts, ti, weights)
            outBlock = candBlock
            outDecoded = candDec

  if bestPartCount == 1:
    inc stats.part1Blocks
  else:
    inc stats.part2Blocks
  stats.totalSse += uint64(bestErr)
