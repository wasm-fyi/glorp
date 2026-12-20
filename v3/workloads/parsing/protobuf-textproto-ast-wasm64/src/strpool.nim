{.push checks: off.}

proc xxh64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

const
  PoolCap* = 262144

type
  StrSpan* = object
    off*: int32
    len*: int32

  StrPool* = object
    buf*: array[PoolCap, uint8]
    used*: int32

proc initPool*(p: var StrPool) =
  p.used = 0

proc pushBytes*(p: var StrPool, src: ptr UncheckedArray[uint8], n: int32): StrSpan =
  if n <= 0 or p.used + n + 1 > PoolCap:
    return StrSpan(off: 0, len: 0)
  let off = p.used
  copyMem(addr p.buf[off], src, n)
  p.buf[off + n] = 0'u8
  p.used = off + n + 1
  StrSpan(off: off, len: n)

proc pushCString*(p: var StrPool, s: cstring): StrSpan =
  var n: int32 = 0
  let pbytes = cast[ptr UncheckedArray[uint8]](s)
  while pbytes[n] != 0'u8:
    n += 1
  p.pushBytes(pbytes, n)

proc spanEq*(p: StrPool, a, b: StrSpan): bool =
  if a.len != b.len:
    return false
  for i in 0 ..< a.len:
    if p.buf[a.off + i] != p.buf[b.off + i]:
      return false
  true

proc spanEqLit*(p: StrPool, a: StrSpan, lit: cstring): bool =
  let lb = cast[ptr UncheckedArray[uint8]](lit)
  var i: int32 = 0
  while lb[i] != 0'u8:
    if i >= a.len or p.buf[a.off + i] != lb[i]:
      return false
    i += 1
  i == a.len

proc spanHash*(p: StrPool, a: StrSpan, seed: uint64): uint64 =
  if a.len <= 0:
    return seed xor 0x9e3779b97f4a7c15'u64
  xxh64(addr p.buf[a.off], csize_t(a.len), seed)

proc hexVal(c: uint8): int32 {.inline.} =
  if c >= uint8('0') and c <= uint8('9'): return int32(c - uint8('0'))
  if c >= uint8('a') and c <= uint8('f'): return int32(c - uint8('a')) + 10
  if c >= uint8('A') and c <= uint8('F'): return int32(c - uint8('A')) + 10
  -1

proc appendUtf8(p: var StrPool, cp: uint32) =
  if cp <= 0x7f'u32:
    if p.used < PoolCap:
      p.buf[p.used] = uint8(cp)
      p.used += 1
  elif cp <= 0x7ff'u32:
    if p.used + 2 <= PoolCap:
      p.buf[p.used] = uint8(0xc0'u32 or (cp shr 6))
      p.buf[p.used + 1] = uint8(0x80'u32 or (cp and 0x3f'u32))
      p.used += 2
  elif cp <= 0xffff'u32:
    if p.used + 3 <= PoolCap:
      p.buf[p.used] = uint8(0xe0'u32 or (cp shr 12))
      p.buf[p.used + 1] = uint8(0x80'u32 or ((cp shr 6) and 0x3f'u32))
      p.buf[p.used + 2] = uint8(0x80'u32 or (cp and 0x3f'u32))
      p.used += 3
  elif cp <= 0x10ffff'u32:
    if p.used + 4 <= PoolCap:
      p.buf[p.used] = uint8(0xf0'u32 or (cp shr 18))
      p.buf[p.used + 1] = uint8(0x80'u32 or ((cp shr 12) and 0x3f'u32))
      p.buf[p.used + 2] = uint8(0x80'u32 or ((cp shr 6) and 0x3f'u32))
      p.buf[p.used + 3] = uint8(0x80'u32 or (cp and 0x3f'u32))
      p.used += 4

proc beginConcatString*(p: StrPool): int32 {.inline.} = p.used

proc appendUnescapedSegment*(p: var StrPool, src: ptr UncheckedArray[uint8], startIdx, endIdx: int32) =
  var i = startIdx
  while i < endIdx and p.used + 4 < PoolCap:
    let c = src[i]
    if c != uint8('\\'):
      p.buf[p.used] = c
      p.used += 1
      i += 1
      continue
    i += 1
    if i >= endIdx:
      break
    let e = src[i]
    i += 1
    case char(e)
    of 'a': p.buf[p.used] = 7'u8; p.used += 1
    of 'b': p.buf[p.used] = 8'u8; p.used += 1
    of 'f': p.buf[p.used] = 12'u8; p.used += 1
    of 'n': p.buf[p.used] = 10'u8; p.used += 1
    of 'r': p.buf[p.used] = 13'u8; p.used += 1
    of 't': p.buf[p.used] = 9'u8; p.used += 1
    of 'v': p.buf[p.used] = 11'u8; p.used += 1
    of '\\', '\'', '"', '?': p.buf[p.used] = e; p.used += 1
    of 'x', 'X':
      var val: int32 = 0
      var count = 0
      while count < 2 and i < endIdx:
        let hv = hexVal(src[i])
        if hv < 0: break
        val = (val shl 4) or hv
        i += 1
        count += 1
      p.buf[p.used] = uint8(val and 0xff)
      p.used += 1
    of 'u':
      var cp: uint32 = 0
      for k in 0 ..< 4:
        if i < endIdx:
          let hv = hexVal(src[i])
          if hv >= 0:
            cp = (cp shl 4) or uint32(hv)
            i += 1
      p.appendUtf8(cp)
    of 'U':
      var cp: uint32 = 0
      for k in 0 ..< 8:
        if i < endIdx:
          let hv = hexVal(src[i])
          if hv >= 0:
            cp = (cp shl 4) or uint32(hv)
            i += 1
      p.appendUtf8(cp)
    of '0'..'7':
      var oct = int32(e - uint8('0'))
      var count = 1
      while count < 3 and i < endIdx and src[i] >= uint8('0') and src[i] <= uint8('7'):
        oct = (oct shl 3) or int32(src[i] - uint8('0'))
        i += 1
        count += 1
      p.buf[p.used] = uint8(oct and 0xff)
      p.used += 1
    else:
      p.buf[p.used] = e
      p.used += 1

proc finishConcatString*(p: var StrPool, startOff: int32): StrSpan =
  let len = p.used - startOff
  if p.used < PoolCap:
    p.buf[p.used] = 0'u8
    p.used += 1
  StrSpan(off: startOff, len: len)
