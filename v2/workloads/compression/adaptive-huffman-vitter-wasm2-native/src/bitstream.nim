const
  MAX_BIT_BYTES* = 16384

type
  BitWriter* = object
    buf*: array[MAX_BIT_BYTES, uint8]
    byteLen*: uint32
    curByte*: uint32
    bitCount*: uint32

  BitReader* = object
    bytePos*: uint32
    byteLen*: uint32
    curByte*: uint32
    bitsLeft*: uint32

proc initBitWriter*(w: var BitWriter) =
  w.byteLen = 0'u32
  w.curByte = 0'u32
  w.bitCount = 0'u32

proc writeBit*(w: var BitWriter, b: uint32) {.inline.} =
  w.curByte = (w.curByte shl 1) or (b and 1'u32)
  inc w.bitCount
  if w.bitCount == 8'u32:
    if w.byteLen < uint32(MAX_BIT_BYTES):
      w.buf[w.byteLen] = uint8(w.curByte and 0xFF'u32)
      inc w.byteLen
    w.curByte = 0'u32
    w.bitCount = 0'u32

proc writeByteBits*(w: var BitWriter, val: uint8) {.inline.} =
  for i in countdown(7, 0):
    w.writeBit((uint32(val) shr i) and 1'u32)

proc flushBits*(w: var BitWriter): uint32 =
  if w.bitCount > 0'u32:
    w.curByte = w.curByte shl (8'u32 - w.bitCount)
    if w.byteLen < uint32(MAX_BIT_BYTES):
      w.buf[w.byteLen] = uint8(w.curByte and 0xFF'u32)
      inc w.byteLen
    w.curByte = 0'u32
    w.bitCount = 0'u32
  result = w.byteLen

proc initBitReader*(r: var BitReader, byteLen: uint32) =
  r.bytePos = 0'u32
  r.byteLen = byteLen
  r.curByte = 0'u32
  r.bitsLeft = 0'u32

proc readBit*(r: var BitReader, buf: openArray[uint8]): uint32 {.inline.} =
  if r.bitsLeft == 0'u32:
    if r.bytePos < r.byteLen:
      r.curByte = uint32(buf[r.bytePos])
      inc r.bytePos
    else:
      r.curByte = 0'u32
    r.bitsLeft = 8'u32
  dec r.bitsLeft
  result = (r.curByte shr r.bitsLeft) and 1'u32

proc readByteBits*(r: var BitReader, buf: openArray[uint8]): uint8 {.inline.} =
  var v = 0'u32
  for _ in 0 ..< 8:
    v = (v shl 1) or r.readBit(buf)
  result = uint8(v and 0xFF'u32)
