# TurboPFor-128 Block Codec (Frame-of-Reference + Adaptive Bitwidth + PFOR Exceptions)

proc pfor_classify_block_hinted*(p: ptr uint32, n: uint32): int32 {.importc, cdecl.}
proc pfor_pack128_simd*(in_vals: ptr uint32, b: uint32, base_val: uint32, out_words: ptr uint32): uint32 {.importc, cdecl.}
proc pfor_unpack128_simd*(in_words: ptr uint32, b: uint32, base_val: uint32, out_vals: ptr uint32) {.importc, cdecl.}
proc pfor_zero_block*(out_vals: ptr uint32, count: uint32) {.importc, cdecl.}
proc pfor_copy_block*(dst: ptr uint32, src: ptr uint32, count: uint32) {.importc, cdecl.}

const
  BLOCK_LEN* = 128

proc bitLen32(v: uint32): int {.inline.} =
  var x = v
  var bits = 0
  while x != 0'u32:
    x = x shr 1
    inc bits
  bits

proc writeU32LE(dst: ptr uint8, pos: var int, v: uint32) {.inline.} =
  let p = cast[ptr UncheckedArray[uint8]](dst)
  p[pos + 0] = uint8(v and 0xff'u32)
  p[pos + 1] = uint8((v shr 8) and 0xff'u32)
  p[pos + 2] = uint8((v shr 16) and 0xff'u32)
  p[pos + 3] = uint8((v shr 24) and 0xff'u32)
  pos += 4

proc readU32LE(src: ptr uint8, pos: var int): uint32 {.inline.} =
  let p = cast[ptr UncheckedArray[uint8]](src)
  result = uint32(p[pos + 0]) or
           (uint32(p[pos + 1]) shl 8) or
           (uint32(p[pos + 2]) shl 16) or
           (uint32(p[pos + 3]) shl 24)
  pos += 4

proc turbopforEncode128*(inBlock: ptr uint32, outBuf: ptr uint8): int =
  let inp = cast[ptr UncheckedArray[uint32]](inBlock)
  let outp = cast[ptr UncheckedArray[uint8]](outBuf)
  var pos = 0

  let kind = pfor_classify_block_hinted(inBlock, uint32(BLOCK_LEN))
  if kind == 0'i32:
    # Mode 0: all-zero fast-path (1 byte header)
    outp[0] = 0'u8
    return 1
  if kind == 1'i32:
    # Mode 1: constant non-zero block (1 byte header + 4 byte value)
    outp[0] = 1'u8
    pos = 1
    writeU32LE(outBuf, pos, inp[0])
    return pos

  # Compute Frame-of-Reference minimum
  var minV = inp[0]
  var maxV = inp[0]
  for i in 1 ..< BLOCK_LEN:
    if inp[i] < minV: minV = inp[i]
    if inp[i] > maxV: maxV = inp[i]

  # Build bitwidth histogram for deltas (inp[i] - minV)
  var hist: array[33, int]
  for i in 0 ..< BLOCK_LEN:
    let d = inp[i] - minV
    inc hist[bitLen32(d)]

  let maxBits = bitLen32(maxV - minV)
  var bestB = maxBits
  var bestCost = BLOCK_LEN * maxBits
  var excCount = 0
  for b in countdown(maxBits - 1, 0):
    excCount += hist[b + 1]
    # Cost: 128*b + 128 bits bitmap? Better: each exception stores 1-byte index + (maxBits - b) high bits
    let cost = BLOCK_LEN * b + excCount * (8 + (maxBits - b)) + (if excCount > 0: 16 else: 0)
    if cost < bestCost:
      bestCost = cost
      bestB = b

  # Mode 2: PFOR (header = 2, bitwidth b, maxBits, excCount, base minV, SIMD-packed words, exceptions)
  var excIdx: array[BLOCK_LEN, uint8]
  var excHigh: array[BLOCK_LEN, uint32]
  var numExc = 0
  let mask = if bestB == 32: 0xffffffff'u32 else: (1'u32 shl bestB) - 1'u32
  for i in 0 ..< BLOCK_LEN:
    let d = inp[i] - minV
    if bestB < 32 and d > mask:
      excIdx[numExc] = uint8(i)
      excHigh[numExc] = d shr bestB
      inc numExc

  outp[0] = 2'u8
  outp[1] = uint8(bestB)
  outp[2] = uint8(numExc)
  outp[3] = uint8(maxBits)
  pos = 4
  writeU32LE(outBuf, pos, minV)

  var words: array[BLOCK_LEN, uint32]
  let nWords = pfor_pack128_simd(inBlock, uint32(bestB), minV, addr words[0])
  for w in 0 ..< int(nWords):
    writeU32LE(outBuf, pos, words[w])

  for e in 0 ..< numExc:
    outp[pos] = excIdx[e]
    inc pos
    writeU32LE(outBuf, pos, excHigh[e])

  pos

proc turbopforDecode128*(inBuf: ptr uint8, outBlock: ptr uint32): int =
  let inp = cast[ptr UncheckedArray[uint8]](inBuf)
  let outp = cast[ptr UncheckedArray[uint32]](outBlock)
  let mode = inp[0]
  if mode == 0'u8:
    pfor_zero_block(outBlock, uint32(BLOCK_LEN))
    return 1
  if mode == 1'u8:
    var pos = 1
    let v = readU32LE(inBuf, pos)
    for i in 0 ..< BLOCK_LEN:
      outp[i] = v
    return pos

  let bestB = int(inp[1])
  let numExc = int(inp[2])
  var pos = 4
  let minV = readU32LE(inBuf, pos)

  let nWords = if bestB == 0: 0 else: ((BLOCK_LEN * bestB + 127) div 128) * 4
  var words: array[BLOCK_LEN, uint32]
  for w in 0 ..< nWords:
    words[w] = readU32LE(inBuf, pos)

  pfor_unpack128_simd(addr words[0], uint32(bestB), minV, outBlock)

  for e in 0 ..< numExc:
    let idx = int(inp[pos])
    inc pos
    let hi = readU32LE(inBuf, pos)
    let low = outp[idx] - minV
    outp[idx] = minV + (low or (hi shl bestB))

  pos
