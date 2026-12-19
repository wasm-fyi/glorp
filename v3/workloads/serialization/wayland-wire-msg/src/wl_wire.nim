type
  WlWriter* = object
    buf*: array[4096, uint8]
    pos*: int
    fds*: array[32, int32]
    fdCount*: int

  WlReader* = object
    data*: ptr uint8
    len*: int
    pos*: int
    fds*: array[32, int32]
    fdCount*: int
    fdPos*: int

proc align4*(n: int): int {.inline.} =
  (n + 3) and (not 3)

proc initWriter*(w: var WlWriter) =
  w.pos = 0
  w.fdCount = 0

proc writeU32*(w: var WlWriter, v: uint32) =
  if w.pos + 4 <= len(w.buf):
    w.buf[w.pos + 0] = uint8(v and 0xff'u32)
    w.buf[w.pos + 1] = uint8((v shr 8) and 0xff'u32)
    w.buf[w.pos + 2] = uint8((v shr 16) and 0xff'u32)
    w.buf[w.pos + 3] = uint8((v shr 24) and 0xff'u32)
    w.pos += 4

proc writeI32*(w: var WlWriter, v: int32) =
  w.writeU32(cast[uint32](v))

proc writeFixed*(w: var WlWriter, intPart: int32, frac256: int32) =
  let raw = (intPart * 256'i32) + frac256
  w.writeI32(raw)

proc writeFd*(w: var WlWriter, fd: int32) =
  if w.fdCount < len(w.fds):
    w.fds[w.fdCount] = fd
    inc w.fdCount

proc writeStr*(w: var WlWriter, s: cstring, slen: int) =
  let totalWithNul = slen + 1
  let padded = align4(totalWithNul)
  w.writeU32(uint32(totalWithNul))
  let p = cast[ptr UncheckedArray[uint8]](s)
  for i in 0 ..< slen:
    if w.pos < len(w.buf):
      w.buf[w.pos] = p[i]
      inc w.pos
  for i in slen ..< padded:
    if w.pos < len(w.buf):
      w.buf[w.pos] = 0'u8
      inc w.pos

proc beginMsg*(w: var WlWriter, objId: uint32, opcode: uint16): int =
  let start = w.pos
  w.writeU32(objId)
  w.writeU32(uint32(opcode))
  start

proc endMsg*(w: var WlWriter, start: int) =
  let msgSize = uint32(w.pos - start)
  let opcode = uint32(w.buf[start + 4]) or (uint32(w.buf[start + 5]) shl 8)
  let word = (msgSize shl 16) or (opcode and 0xffff'u32)
  w.buf[start + 4] = uint8(word and 0xff'u32)
  w.buf[start + 5] = uint8((word shr 8) and 0xff'u32)
  w.buf[start + 6] = uint8((word shr 16) and 0xff'u32)
  w.buf[start + 7] = uint8((word shr 24) and 0xff'u32)

proc initReader*(r: var WlReader, data: ptr uint8, length: int, fds: openArray[int32], fdCount: int) =
  r.data = data
  r.len = length
  r.pos = 0
  r.fdCount = fdCount
  r.fdPos = 0
  for i in 0 ..< min(fdCount, len(r.fds)):
    r.fds[i] = fds[i]

proc readU32*(r: var WlReader): uint32 =
  if r.pos + 4 > r.len:
    return 0'u32
  let p = cast[ptr UncheckedArray[uint8]](r.data)
  let v = uint32(p[r.pos]) or
          (uint32(p[r.pos + 1]) shl 8) or
          (uint32(p[r.pos + 2]) shl 16) or
          (uint32(p[r.pos + 3]) shl 24)
  r.pos += 4
  v

proc readI32*(r: var WlReader): int32 =
  cast[int32](r.readU32())

proc readFd*(r: var WlReader): int32 =
  if r.fdPos < r.fdCount:
    result = r.fds[r.fdPos]
    inc r.fdPos
  else:
    result = -1

proc skipStr*(r: var WlReader): uint32 =
  let slen = int(r.readU32())
  let padded = align4(slen)
  var h = 2166136261'u32
  let p = cast[ptr UncheckedArray[uint8]](r.data)
  if r.pos + padded <= r.len and slen > 0:
    for i in 0 ..< slen - 1:
      h = (h xor uint32(p[r.pos + i])) * 16777619'u32
    r.pos += padded
  h
