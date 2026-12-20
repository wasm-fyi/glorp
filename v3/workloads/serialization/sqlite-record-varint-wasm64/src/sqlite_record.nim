import sqlite_varint

const
  MAX_COLS* = 8
  MAX_TEXT_LEN* = 64

type
  ColKind* = enum
    ckNull = 0
    ckInt = 1
    ckFloat = 2
    ckText = 3
    ckBlob = 4

  ColumnVal* = object
    kind*: ColKind
    intVal*: int64
    fltVal*: float64
    len*: int32
    bytes*: array[MAX_TEXT_LEN, uint8]

  Record* = object
    numCols*: int32
    cols*: array[MAX_COLS, ColumnVal]

proc selectIntSerialType*(v: int64): uint64 {.inline.} =
  if v == 0: return 8'u64
  if v == 1: return 9'u64
  if v >= -128 and v <= 127: return 1'u64
  if v >= -32768 and v <= 32767: return 2'u64
  if v >= -8388608 and v <= 8388607: return 3'u64
  if v >= -2147483648'i64 and v <= 2147483647'i64: return 4'u64
  if v >= -140737488355328'i64 and v <= 140737488355327'i64: return 5'u64
  return 6'u64

proc serialTypeSize*(st: uint64): int32 {.inline.} =
  case st
  of 0'u64, 8'u64, 9'u64: 0'i32
  of 1'u64: 1'i32
  of 2'u64: 2'i32
  of 3'u64: 3'i32
  of 4'u64: 4'i32
  of 5'u64: 6'i32
  of 6'u64, 7'u64: 8'i32
  else:
    if st >= 12'u64:
      int32((st - 12'u64) shr 1)
    else:
      0'i32

proc writeBeInt(buf: ptr UncheckedArray[uint8]; pos: int32; nBytes: int32; v: int64) {.inline.} =
  let u = cast[uint64](v)
  var i = nBytes - 1
  var p = pos
  while i >= 0:
    buf[p] = uint8((u shr (i * 8)) and 0xff'u64)
    inc p
    dec i

proc readBeInt(buf: ptr UncheckedArray[uint8]; pos: int32; nBytes: int32): int64 {.inline.} =
  var u = 0'u64
  for i in 0 ..< nBytes:
    u = (u shl 8) or uint64(buf[pos + i])
  let shift = (8 - nBytes) * 8
  if shift > 0:
    return cast[int64](u shl shift) shr shift
  return cast[int64](u)

proc colSerialType(c: ptr ColumnVal): uint64 =
  case c.kind
  of ckNull: 0'u64
  of ckInt: selectIntSerialType(c.intVal)
  of ckFloat: 7'u64
  of ckBlob: 12'u64 + uint64(c.len) * 2'u64
  of ckText: 13'u64 + uint64(c.len) * 2'u64

proc encodeRecord*(rec: ptr Record; outBuf: ptr UncheckedArray[uint8]; cap: int32): int32 =
  var stypes: array[MAX_COLS, uint64]
  var typeBytes = 0'i32
  var bodyBytes = 0'i32

  for i in 0 ..< rec.numCols:
    let st = colSerialType(addr rec.cols[i])
    stypes[i] = st
    typeBytes += varintLen(st)
    bodyBytes += serialTypeSize(st)

  # Header size varint includes itself
  var hdrLenSize = 1'i32
  if 1 + typeBytes > 127:
    hdrLenSize = varintLen(uint64(2 + typeBytes))
  let hdrSize = hdrLenSize + typeBytes
  if hdrSize + bodyBytes > cap:
    return -1'i32

  var pos = putVarint(outBuf, 0, uint64(hdrSize))
  for i in 0 ..< rec.numCols:
    pos += putVarint(outBuf, pos, stypes[i])

  for i in 0 ..< rec.numCols:
    let st = stypes[i]
    let c = addr rec.cols[i]
    case c.kind
    of ckNull:
      discard
    of ckInt:
      let sz = serialTypeSize(st)
      if sz > 0:
        writeBeInt(outBuf, pos, sz, c.intVal)
        pos += sz
    of ckFloat:
      let bits = cast[int64](c.fltVal)
      writeBeInt(outBuf, pos, 8, bits)
      pos += 8
    of ckText, ckBlob:
      for j in 0 ..< c.len:
        outBuf[pos + j] = c.bytes[j]
      pos += c.len

  return pos

proc decodeRecord*(buf: ptr UncheckedArray[uint8]; length: int32; rec: ptr Record): bool =
  if length <= 0:
    return false
  let (hdrSizeU, hdrVarLen) = getVarint(buf, 0, length)
  if hdrVarLen == 0 or hdrSizeU > uint64(length):
    return false
  let hdrSize = int32(hdrSizeU)
  if hdrSize < hdrVarLen:
    return false

  var stypes: array[MAX_COLS, uint64]
  var hPos = hdrVarLen
  var nCols = 0'i32
  while hPos < hdrSize:
    if nCols >= MAX_COLS:
      return false
    let (st, vn) = getVarint(buf, hPos, hdrSize)
    if vn == 0:
      return false
    stypes[nCols] = st
    hPos += vn
    inc nCols

  rec.numCols = nCols
  var bPos = hdrSize
  for i in 0 ..< nCols:
    let st = stypes[i]
    let c = addr rec.cols[i]
    case st
    of 0'u64:
      c.kind = ckNull
      c.intVal = 0
      c.fltVal = 0.0
      c.len = 0
    of 8'u64:
      c.kind = ckInt
      c.intVal = 0
    of 9'u64:
      c.kind = ckInt
      c.intVal = 1
    of 1'u64, 2'u64, 3'u64, 4'u64, 5'u64, 6'u64:
      let sz = serialTypeSize(st)
      if bPos + sz > length:
        return false
      c.kind = ckInt
      c.intVal = readBeInt(buf, bPos, sz)
      bPos += sz
    of 7'u64:
      if bPos + 8 > length:
        return false
      c.kind = ckFloat
      c.fltVal = cast[float64](readBeInt(buf, bPos, 8))
      bPos += 8
    else:
      if st < 12'u64:
        return false
      let sz = serialTypeSize(st)
      if sz > MAX_TEXT_LEN or bPos + sz > length:
        return false
      c.kind = if (st and 1'u64) == 1'u64: ckText else: ckBlob
      c.len = sz
      for j in 0 ..< sz:
        c.bytes[j] = buf[bPos + j]
      bPos += sz

  return bPos == length

proc encodeTableLeafCell*(rowid: uint64; rec: ptr Record; outBuf: ptr UncheckedArray[uint8]; cap: int32): int32 =
  var tmpRec: array[512, uint8]
  let recLen = encodeRecord(rec, cast[ptr UncheckedArray[uint8]](addr tmpRec[0]), 512)
  if recLen < 0:
    return -1'i32
  let hdrLen = varintLen(uint64(recLen)) + varintLen(rowid)
  if hdrLen + recLen > cap:
    return -1'i32
  var pos = putVarint(outBuf, 0, uint64(recLen))
  pos += putVarint(outBuf, pos, rowid)
  for i in 0 ..< recLen:
    outBuf[pos + i] = tmpRec[i]
  return pos + recLen

proc decodeTableLeafCell*(buf: ptr UncheckedArray[uint8]; length: int32; rec: ptr Record): tuple[rowid: uint64, cellBytes: int32, ok: bool] =
  let (payLenU, n1) = getVarint(buf, 0, length)
  if n1 == 0:
    return (0'u64, 0'i32, false)
  let (rowid, n2) = getVarint(buf, n1, length)
  if n2 == 0 or payLenU > uint64(length):
    return (0'u64, 0'i32, false)
  let payLen = int32(payLenU)
  let start = n1 + n2
  if start + payLen > length:
    return (0'u64, 0'i32, false)
  let ok = decodeRecord(cast[ptr UncheckedArray[uint8]](addr buf[start]), payLen, rec)
  return (rowid, start + payLen, ok)
