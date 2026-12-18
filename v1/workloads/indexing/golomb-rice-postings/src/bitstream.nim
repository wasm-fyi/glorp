{.push checks: off.}

const
  MAX_STREAM_BYTES* = 131072

type
  BitStreamBuf* = array[MAX_STREAM_BYTES, uint8]

  BitWriter* = object
    buf*: ptr BitStreamBuf
    byteOffset*: int
    bitPos*: uint32
    curByte*: uint8
    curBits*: uint8

  BitReader* = object
    buf*: ptr BitStreamBuf
    baseByte*: int
    bitPos*: uint32
    totalBits*: uint32

proc initWriter*(w: var BitWriter, buf: ptr BitStreamBuf, startByte: int) =
  w.buf = buf
  w.byteOffset = startByte
  w.bitPos = 0'u32
  w.curByte = 0'u8
  w.curBits = 0'u8

proc writeBit*(w: var BitWriter, bit: uint32) {.inline.} =
  w.curByte = (w.curByte shl 1) or uint8(bit and 1'u32)
  inc w.curBits
  inc w.bitPos
  if w.curBits == 8'u8:
    w.buf[][w.byteOffset] = w.curByte
    inc w.byteOffset
    w.curByte = 0'u8
    w.curBits = 0'u8

proc writeBits*(w: var BitWriter, val: uint32, nbits: int) {.inline.} =
  var i = nbits - 1
  while i >= 0:
    w.writeBit((val shr uint32(i)) and 1'u32)
    dec i

proc writeUnary*(w: var BitWriter, q: uint32) {.inline.} =
  var rem = q
  while rem >= 8'u32 and w.curBits == 0'u8:
    w.buf[][w.byteOffset] = 0xFF'u8
    inc w.byteOffset
    w.bitPos += 8'u32
    rem -= 8'u32
  while rem > 0'u32:
    w.writeBit(1'u32)
    dec rem
  w.writeBit(0'u32)

proc flush*(w: var BitWriter): int =
  if w.curBits > 0'u8:
    w.curByte = w.curByte shl (8'u8 - w.curBits)
    w.buf[][w.byteOffset] = w.curByte
    inc w.byteOffset
    w.curByte = 0'u8
    w.curBits = 0'u8
  w.byteOffset

proc initReader*(r: var BitReader, buf: ptr BitStreamBuf, baseByte: int, totalBits: uint32) =
  r.buf = buf
  r.baseByte = baseByte
  r.bitPos = 0'u32
  r.totalBits = totalBits

proc seek*(r: var BitReader, bitOffset: uint32) {.inline.} =
  r.bitPos = bitOffset

proc readBit*(r: var BitReader): uint32 {.inline.} =
  let bIdx = r.baseByte + int(r.bitPos shr 3)
  let shift = 7'u32 - (r.bitPos and 7'u32)
  inc r.bitPos
  uint32((r.buf[][bIdx] shr shift) and 1'u8)

proc readBits*(r: var BitReader, nbits: int): uint32 {.inline.} =
  var v = 0'u32
  var i = 0
  while i < nbits:
    v = (v shl 1) or r.readBit()
    inc i
  v

proc readUnary*(r: var BitReader): uint32 {.inline.} =
  var q = 0'u32
  while r.bitPos < r.totalBits:
    if r.readBit() == 0'u32:
      return q
    inc q
  q
