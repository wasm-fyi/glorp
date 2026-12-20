# Tight bit-aligned 64-bit word accumulator for arbitrary 0..32-bit packed deltas

const
  FRAME_LEN* = 64
  MAX_PACKED_WORDS* = 8192

type
  BitWriter* = object
    words*: array[MAX_PACKED_WORDS, uint32]
    wordCount*: uint32
    accum*: uint64
    bitPos*: uint32

proc initBitWriter*(w: var BitWriter) =
  w.wordCount = 0'u32
  w.accum = 0'u64
  w.bitPos = 0'u32

proc bitWidth32*(v: uint32): uint8 =
  if v == 0'u32:
    return 0'u8
  var x = v
  var bits: uint8 = 0'u8
  while x != 0'u32:
    x = x shr 1
    inc bits
  result = bits

proc writeBits*(w: var BitWriter, val: uint32, width: uint8) {.inline.} =
  if width == 0'u8:
    return
  let mask =
    if width == 32'u8: 0xFFFF_FFFF'u64
    else: (1'u64 shl width) - 1'u64
  w.accum = w.accum or ((uint64(val) and mask) shl w.bitPos)
  w.bitPos += uint32(width)
  if w.bitPos >= 32'u32:
    if w.wordCount < uint32(MAX_PACKED_WORDS):
      w.words[w.wordCount] = uint32(w.accum and 0xFFFF_FFFF'u64)
      inc w.wordCount
    w.accum = w.accum shr 32
    w.bitPos -= 32'u32

proc alignToWord*(w: var BitWriter) =
  if w.bitPos > 0'u32:
    if w.wordCount < uint32(MAX_PACKED_WORDS):
      w.words[w.wordCount] = uint32(w.accum and 0xFFFF_FFFF'u64)
      inc w.wordCount
    w.accum = 0'u64
    w.bitPos = 0'u32

proc readBitsAt*(words: openArray[uint32], startWord: uint32, elemIdx: uint32, width: uint8): uint32 {.inline.} =
  if width == 0'u8:
    return 0'u32
  let totalBitOffset = elemIdx * uint32(width)
  let wordIdx = startWord + (totalBitOffset shr 5)
  let bitInWord = totalBitOffset and 31'u32
  let lo = uint64(words[wordIdx])
  let hi =
    if bitInWord + uint32(width) > 32'u32: uint64(words[wordIdx + 1'u32])
    else: 0'u64
  let combined = lo or (hi shl 32)
  let mask =
    if width == 32'u8: 0xFFFF_FFFF'u64
    else: (1'u64 shl width) - 1'u64
  result = uint32((combined shr bitInWord) and mask)
