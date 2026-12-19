# 64-bit RDF Term Dictionary backed by vendored XXH64 and static arena buffers.

proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc sparql_term_sig16*(bytes16: pointer): uint32 {.importc, cdecl.}

const
  MAX_TERMS* = 2048
  DICT_HT_SIZE* = 4096 # power of 2
  STR_POOL_CAP* = 65536

  TAG_IRI* = 1'u64
  TAG_STR* = 2'u64
  TAG_INT* = 3'u64

type
  TermMeta* = object
    offset*: uint32
    length*: uint16
    tag*: uint8
    pad*: uint8
    intVal*: int32
    hash*: uint64

var
  gStrPool*: array[STR_POOL_CAP, uint8]
  gStrTop*: uint32 = 0
  gTermMeta*: array[MAX_TERMS, TermMeta]
  gNumTerms*: uint32 = 0
  gHtSlots*: array[DICT_HT_SIZE, uint32] # 0 = empty, else (termIdx + 1)
  gTermScratch*: array[64, uint8]

proc dictReset*() =
  gStrTop = 0
  gNumTerms = 0
  for i in 0 ..< DICT_HT_SIZE:
    gHtSlots[i] = 0'u32

proc makeTermId(tag: uint8, idx: uint32): uint64 {.inline.} =
  (uint64(tag) shl 56) or uint64(idx)

proc termTag*(id: uint64): uint8 {.inline.} =
  uint8((id shr 56) and 0xFF'u64)

proc termIdx*(id: uint64): uint32 {.inline.} =
  uint32(id and 0x00FFFFFF'u64)

proc termIntVal*(id: uint64): int32 {.inline.} =
  let idx = termIdx(id)
  if idx == 0 or idx > gNumTerms: return 0'i32
  gTermMeta[idx - 1].intVal

proc internTermBytes*(buf: pointer, length: int32, tag: uint8, intVal: int32): uint64 =
  let h = XXH64(buf, csize_t(length), uint64(tag) * 0x9E3779B97F4A7C15'u64)
  let mask = uint32(DICT_HT_SIZE - 1)
  var slot = uint32(h) and mask
  let src = cast[ptr UncheckedArray[uint8]](buf)

  while true:
    let entry = gHtSlots[slot]
    if entry == 0'u32:
      # Insert new term
      let idx = gNumTerms
      gNumTerms += 1
      let off = gStrTop
      for i in 0 ..< length:
        gStrPool[int(off) + i] = src[i]
      gStrTop += uint32(length)

      gTermMeta[idx].offset = off
      gTermMeta[idx].length = uint16(length)
      gTermMeta[idx].tag = tag
      gTermMeta[idx].intVal = intVal
      gTermMeta[idx].hash = h

      let oneBased = idx + 1
      gHtSlots[slot] = oneBased
      return makeTermId(tag, oneBased)

    let tidx = entry - 1
    if gTermMeta[tidx].tag == tag and
       int32(gTermMeta[tidx].length) == length and
       gTermMeta[tidx].hash == h:
      var eq = true
      let off = int(gTermMeta[tidx].offset)
      for i in 0 ..< length:
        if gStrPool[off + i] != src[i]:
          eq = false
          break
      if eq:
        return makeTermId(tag, entry)

    slot = (slot + 1'u32) and mask

proc writeAsciiNum(dst: ptr UncheckedArray[uint8], pos: var int32, val: uint32) =
  var tmp: array[16, uint8]
  var v = val
  var n = 0
  if v == 0'u32:
    dst[pos] = uint8(ord('0'))
    pos += 1
    return
  while v > 0'u32:
    tmp[n] = uint8(ord('0') + int(v mod 10'u32))
    v = v div 10'u32
    n += 1
  while n > 0:
    n -= 1
    dst[pos] = tmp[n]
    pos += 1

proc internPrefixed*(prefix: cstring, num: uint32, tag: uint8): uint64 =
  let p = cast[ptr UncheckedArray[uint8]](prefix)
  var pos: int32 = 0
  while p[pos] != 0'u8:
    gTermScratch[pos] = p[pos]
    pos += 1
  writeAsciiNum(cast[ptr UncheckedArray[uint8]](addr gTermScratch[0]), pos, num)
  internTermBytes(addr gTermScratch[0], pos, tag, int32(num))

proc internStatic*(s: cstring, tag: uint8): uint64 =
  let p = cast[ptr UncheckedArray[uint8]](s)
  var n: int32 = 0
  while p[n] != 0'u8:
    n += 1
  internTermBytes(s, n, tag, 0'i32)

proc internInt*(v: int32): uint64 =
  var pos: int32 = 0
  let p = cast[ptr UncheckedArray[uint8]](addr gTermScratch[0])
  p[pos] = uint8(ord('#'))
  pos += 1
  if v < 0'i32:
    p[pos] = uint8(ord('-'))
    pos += 1
    writeAsciiNum(p, pos, uint32(-v))
  else:
    writeAsciiNum(p, pos, uint32(v))
  internTermBytes(addr gTermScratch[0], pos, uint8(TAG_INT), v)

proc termSignature*(id: uint64): uint64 =
  if id == 0'u64: return 0'u64
  let idx = termIdx(id)
  if idx == 0'u32 or idx > gNumTerms: return 0'u64
  let m = gTermMeta[idx - 1]
  var buf16: array[16, uint8]
  for i in 0 ..< 16: buf16[i] = 0'u8
  let copyLen = if int(m.length) < 16: int(m.length) else: 16
  for i in 0 ..< copyLen:
    buf16[i] = gStrPool[int(m.offset) + i]
  let sig32 = sparql_term_sig16(addr buf16[0])
  m.hash xor (uint64(sig32) shl 17)
