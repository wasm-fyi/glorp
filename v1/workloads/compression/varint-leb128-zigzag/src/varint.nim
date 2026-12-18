{.push checks: off.}

proc zigzagEncode32*(v: int32): uint32 {.inline.} =
  let uv = cast[uint32](v)
  let mask = cast[uint32](v shr 31)
  (uv shl 1) xor mask

proc zigzagDecode32*(u: uint32): int32 {.inline.} =
  let half = u shr 1
  let mask = 0'u32 - (u and 1'u32)
  cast[int32](half xor mask)

proc zigzagEncode64*(v: int64): uint64 {.inline.} =
  let uv = cast[uint64](v)
  let mask = cast[uint64](v shr 63)
  (uv shl 1) xor mask

proc zigzagDecode64*(u: uint64): int64 {.inline.} =
  let half = u shr 1
  let mask = 0'u64 - (u and 1'u64)
  cast[int64](half xor mask)

proc encodeULEB128_64*(val: uint64, dst: var openArray[uint8], pos: int): int =
  var v = val
  var p = pos
  while true:
    var b = uint8(v and 0x7F'u64)
    v = v shr 7
    if v != 0'u64:
      b = b or 0x80'u8
    if p >= dst.len:
      return -1
    dst[p] = b
    inc p
    if v == 0'u64:
      break
  result = p

proc decodeULEB128_64*(src: openArray[uint8], srcLen: int, pos: var int, outVal: var uint64): bool =
  var acc = 0'u64
  var shift = 0
  var p = pos
  while p < srcLen and shift < 70:
    let b = src[p]
    inc p
    acc = acc or (uint64(b and 0x7F'u8) shl shift)
    if (b and 0x80'u8) == 0'u8:
      pos = p
      outVal = acc
      return true
    shift += 7
  return false

proc encodeSLEB128_64*(val: int64, dst: var openArray[uint8], pos: int): int =
  var v = val
  var p = pos
  while true:
    var b = uint8(cast[uint64](v) and 0x7F'u64)
    v = v shr 7
    let signBit = (b and 0x40'u8) != 0'u8
    let done = (v == 0 and not signBit) or (v == -1 and signBit)
    if not done:
      b = b or 0x80'u8
    if p >= dst.len:
      return -1
    dst[p] = b
    inc p
    if done:
      break
  result = p

proc decodeSLEB128_64*(src: openArray[uint8], srcLen: int, pos: var int, outVal: var int64): bool =
  var acc = 0'u64
  var shift = 0
  var p = pos
  var lastByte = 0'u8
  while p < srcLen and shift < 70:
    lastByte = src[p]
    inc p
    acc = acc or (uint64(lastByte and 0x7F'u8) shl shift)
    shift += 7
    if (lastByte and 0x80'u8) == 0'u8:
      if shift < 64 and (lastByte and 0x40'u8) != 0'u8:
        acc = acc or (not 0'u64 shl shift)
      pos = p
      outVal = cast[int64](acc)
      return true
  return false

proc encodeDeltaZigZag*(vals: openArray[int64], count: int, dst: var openArray[uint8]): int =
  var pos = 0
  var prev = 0'i64
  for i in 0 ..< count:
    let delta = vals[i] - prev
    prev = vals[i]
    let zz = zigzagEncode64(delta)
    pos = encodeULEB128_64(zz, dst, pos)
    if pos < 0:
      return -1
  result = pos

proc decodeDeltaZigZag*(src: openArray[uint8], srcLen: int, dst: var openArray[int64], count: int): bool =
  var pos = 0
  var prev = 0'i64
  for i in 0 ..< count:
    var zz = 0'u64
    if not decodeULEB128_64(src, srcLen, pos, zz):
      return false
    let delta = zigzagDecode64(zz)
    prev = prev + delta
    dst[i] = prev
  result = (pos == srcLen)

{.pop.}
