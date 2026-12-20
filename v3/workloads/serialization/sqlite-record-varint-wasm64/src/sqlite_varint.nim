## SQLite3 9-byte big-endian Huffman-free varint codec.
## Bytes 0..7 carry 7 bits each with MSB=1 continuation flag; byte 8 carries 8 bits.

proc varintLen*(v: uint64): int32 {.inline.} =
  if v <= 0x7f'u64: return 1
  if v <= 0x3fff'u64: return 2
  if v <= 0x1fffff'u64: return 3
  if v <= 0x0fffffff'u64: return 4
  if v <= 0x07ffffffff'u64: return 5
  if v <= 0x03ffffffffff'u64: return 6
  if v <= 0x01ffffffffffff'u64: return 7
  if v <= 0x00ffffffffffffff'u64: return 8
  return 9

proc putVarint*(buf: ptr UncheckedArray[uint8]; pos: int32; v: uint64): int32 =
  if (v and (0xff000000'u64 shl 32)) != 0'u64:
    buf[pos + 8] = uint8(v and 0xff'u64)
    var x = v shr 8
    var i = 7
    while i >= 0:
      buf[pos + i] = uint8((x and 0x7f'u64) or 0x80'u64)
      x = x shr 7
      dec i
    return 9

  var tmp: array[9, uint8]
  var x = v
  var n = 0
  while true:
    let flag = if n > 0: 0x80'u8 else: 0x00'u8
    tmp[n] = uint8(x and 0x7f'u64) or flag
    inc n
    x = x shr 7
    if x == 0'u64:
      break
  for j in 0 ..< n:
    buf[pos + j] = tmp[n - 1 - j]
  return int32(n)

proc getVarint*(buf: ptr UncheckedArray[uint8]; pos, limit: int32): tuple[val: uint64, n: int32] =
  var v = 0'u64
  for i in 0 ..< 8:
    if pos + i >= limit:
      return (0'u64, 0'i32)
    let b = buf[pos + i]
    v = (v shl 7) or uint64(b and 0x7f'u8)
    if (b and 0x80'u8) == 0'u8:
      return (v, int32(i + 1))
  if pos + 8 >= limit:
    return (0'u64, 0'i32)
  v = (v shl 8) or uint64(buf[pos + 8])
  return (v, 9'i32)
