{.push checks: off.}

const
  MAX_TERMS* = 2048
  DICT_HASH_SZ* = 4096
  STR_ARENA_SZ* = 65536
  INVALID_TERM* = 0xFFFF_FFFF'u32

type
  TermEntry* = object
    off*: uint32
    len*: uint16
    hash*: uint64

  StringDict* = object
    entries*: array[MAX_TERMS, TermEntry]
    buckets*: array[DICT_HASH_SZ, uint32]
    arena*: array[STR_ARENA_SZ, uint8]
    termCount*: uint32
    arenaUsed*: uint32

proc initDict*(d: var StringDict) =
  d.termCount = 0'u32
  d.arenaUsed = 0'u32
  for i in 0 ..< DICT_HASH_SZ:
    d.buckets[i] = INVALID_TERM

proc hashBytes(p: ptr UncheckedArray[uint8], n: uint32): uint64 {.inline.} =
  var h = 14695981039346656037'u64
  for i in 0'u32 ..< n:
    h = (h xor uint64(p[i])) * 1099511628211'u64
  h

proc bytesEq(a: ptr UncheckedArray[uint8], b: ptr UncheckedArray[uint8], n: uint32): bool {.inline.} =
  for i in 0'u32 ..< n:
    if a[i] != b[i]:
      return false
  true

proc internBytes*(d: var StringDict, p: ptr UncheckedArray[uint8], n: uint32): uint32 =
  let h = hashBytes(p, n)
  var slot = uint32(h and uint64(DICT_HASH_SZ - 1))
  while true:
    let existing = d.buckets[slot]
    if existing == INVALID_TERM:
      break
    let ent = d.entries[existing]
    if ent.hash == h and uint32(ent.len) == n:
      let stored = cast[ptr UncheckedArray[uint8]](addr d.arena[ent.off])
      if bytesEq(stored, p, n):
        return existing
    slot = (slot + 1'u32) and uint32(DICT_HASH_SZ - 1)

  if d.termCount >= uint32(MAX_TERMS) or d.arenaUsed + n > uint32(STR_ARENA_SZ):
    return INVALID_TERM

  let id = d.termCount
  d.termCount += 1'u32
  let off = d.arenaUsed
  for i in 0'u32 ..< n:
    d.arena[off + i] = p[i]
  d.arenaUsed += n

  d.entries[id] = TermEntry(off: off, len: uint16(n), hash: h)
  d.buckets[slot] = id
  id

proc internStr*(d: var StringDict, s: string): uint32 =
  if s.len == 0:
    return internBytes(d, nil, 0'u32)
  internBytes(d, cast[ptr UncheckedArray[uint8]](unsafeAddr s[0]), uint32(s.len))

proc lookupStr*(d: var StringDict, s: string): uint32 =
  let n = uint32(s.len)
  let p = if n == 0: nil else: cast[ptr UncheckedArray[uint8]](unsafeAddr s[0])
  let h = hashBytes(p, n)
  var slot = uint32(h and uint64(DICT_HASH_SZ - 1))
  while true:
    let existing = d.buckets[slot]
    if existing == INVALID_TERM:
      return INVALID_TERM
    let ent = d.entries[existing]
    if ent.hash == h and uint32(ent.len) == n:
      let stored = cast[ptr UncheckedArray[uint8]](addr d.arena[ent.off])
      if bytesEq(stored, p, n):
        return existing
    slot = (slot + 1'u32) and uint32(DICT_HASH_SZ - 1)

proc internFormatted*(d: var StringDict, prefix: string, num: uint32): uint32 =
  var buf: array[64, uint8]
  var pos = 0
  for i in 0 ..< prefix.len:
    if pos < 48:
      buf[pos] = uint8(prefix[i])
      pos += 1
  var digits: array[16, uint8]
  var dlen = 0
  var x = num
  if x == 0'u32:
    digits[0] = uint8('0')
    dlen = 1
  else:
    while x > 0'u32:
      digits[dlen] = uint8(ord('0') + int(x mod 10'u32))
      dlen += 1
      x = x div 10'u32
  while dlen > 0:
    dlen -= 1
    buf[pos] = digits[dlen]
    pos += 1
  internBytes(d, cast[ptr UncheckedArray[uint8]](addr buf[0]), uint32(pos))

proc termHash*(d: var StringDict, id: uint32): uint64 {.inline.} =
  if id >= d.termCount: return 0'u64
  d.entries[id].hash
