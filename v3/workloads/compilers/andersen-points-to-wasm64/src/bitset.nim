{.push checks: off.}

const
  MAX_CHUNKS* = 32768
  CHUNK_WORDS* = 4
  CHUNK_BITS*  = 256'u32

type
  BitChunk* = object
    base*: uint16 # chunk index = bit div 256
    next*: int32  # -1 if end
    words*: array[CHUNK_WORDS, uint64]

  SparseBitset* = object
    head*: int32

var
  gChunks*: array[MAX_CHUNKS, BitChunk]
  gNumAllocated*: int32 = 0
  gFreeHead*: int32 = -1

proc resetBitsetPool*() =
  gNumAllocated = 0
  gFreeHead = -1

proc allocChunk(base: uint16, next: int32): int32 {.inline.} =
  if gFreeHead >= 0:
    result = gFreeHead
    gFreeHead = gChunks[result].next
  else:
    if gNumAllocated >= MAX_CHUNKS:
      return -1
    result = gNumAllocated
    gNumAllocated += 1
  gChunks[result].base = base
  gChunks[result].next = next
  for i in 0 ..< CHUNK_WORDS:
    gChunks[result].words[i] = 0'u64

proc freeChunk(idx: int32) {.inline.} =
  gChunks[idx].next = gFreeHead
  gFreeHead = idx

proc sbInit*(sb: var SparseBitset) {.inline.} =
  sb.head = -1

proc sbFree*(sb: var SparseBitset) =
  var cur = sb.head
  while cur >= 0:
    let nxt = gChunks[cur].next
    freeChunk(cur)
    cur = nxt
  sb.head = -1

proc sbEmpty*(sb: SparseBitset): bool {.inline.} =
  sb.head < 0

proc sbSet*(sb: var SparseBitset, bit: uint32): bool =
  let base = uint16(bit shr 8)
  let inChunk = bit and 255'u32
  let wIdx = int(inChunk shr 6)
  let mask = 1'u64 shl (inChunk and 63'u32)

  var prev = -1'i32
  var cur = sb.head
  while cur >= 0 and gChunks[cur].base < base:
    prev = cur
    cur = gChunks[cur].next

  if cur >= 0 and gChunks[cur].base == base:
    let oldW = gChunks[cur].words[wIdx]
    if (oldW and mask) != 0'u64:
      return false
    gChunks[cur].words[wIdx] = oldW or mask
    return true

  let nc = allocChunk(base, cur)
  if nc < 0: return false
  gChunks[nc].words[wIdx] = mask
  if prev < 0:
    sb.head = nc
  else:
    gChunks[prev].next = nc
  true

proc sbTest*(sb: SparseBitset, bit: uint32): bool =
  let base = uint16(bit shr 8)
  let inChunk = bit and 255'u32
  let wIdx = int(inChunk shr 6)
  let mask = 1'u64 shl (inChunk and 63'u32)
  var cur = sb.head
  while cur >= 0 and gChunks[cur].base < base:
    cur = gChunks[cur].next
  if cur >= 0 and gChunks[cur].base == base:
    return (gChunks[cur].words[wIdx] and mask) != 0'u64
  false

proc sbEquals*(a, b: SparseBitset): bool =
  var ca = a.head
  var cb = b.head
  while ca >= 0 and cb >= 0:
    if gChunks[ca].base != gChunks[cb].base: return false
    for i in 0 ..< CHUNK_WORDS:
      if gChunks[ca].words[i] != gChunks[cb].words[i]: return false
    ca = gChunks[ca].next
    cb = gChunks[cb].next
  ca == -1 and cb == -1

proc sbSubset*(sub, sup: SparseBitset): bool =
  var cs = sub.head
  var cp = sup.head
  while cs >= 0:
    while cp >= 0 and gChunks[cp].base < gChunks[cs].base:
      cp = gChunks[cp].next
    if cp < 0 or gChunks[cp].base != gChunks[cs].base:
      return false
    for i in 0 ..< CHUNK_WORDS:
      if (gChunks[cs].words[i] and (not gChunks[cp].words[i])) != 0'u64:
        return false
    cs = gChunks[cs].next
    cp = gChunks[cp].next
  true

proc sbUnion*(dst: var SparseBitset, src: SparseBitset): bool =
  var changed = false
  var prev = -1'i32
  var cd = dst.head
  var cs = src.head

  while cs >= 0:
    while cd >= 0 and gChunks[cd].base < gChunks[cs].base:
      prev = cd
      cd = gChunks[cd].next
    if cd >= 0 and gChunks[cd].base == gChunks[cs].base:
      for i in 0 ..< CHUNK_WORDS:
        let sw = gChunks[cs].words[i]
        let dw = gChunks[cd].words[i]
        let nw = dw or sw
        if nw != dw:
          gChunks[cd].words[i] = nw
          changed = true
      prev = cd
      cd = gChunks[cd].next
      cs = gChunks[cs].next
    else:
      let nc = allocChunk(gChunks[cs].base, cd)
      if nc < 0: return changed
      var anyNonZero = false
      for i in 0 ..< CHUNK_WORDS:
        let w = gChunks[cs].words[i]
        gChunks[nc].words[i] = w
        if w != 0'u64: anyNonZero = true
      if anyNonZero: changed = true
      if prev < 0:
        dst.head = nc
      else:
        gChunks[prev].next = nc
      prev = nc
      cs = gChunks[cs].next
  changed

proc sbCount*(sb: SparseBitset): uint32 =
  var cur = sb.head
  while cur >= 0:
    for i in 0 ..< CHUNK_WORDS:
      var w = gChunks[cur].words[i]
      while w != 0'u64:
        result += 1
        w = w and (w - 1'u64)
    cur = gChunks[cur].next

proc sbHash*(sb: SparseBitset, hIn: uint64): uint64 =
  var h = hIn
  var cur = sb.head
  while cur >= 0:
    h = (h xor uint64(gChunks[cur].base)) * 1099511628211'u64
    for i in 0 ..< CHUNK_WORDS:
      h = (h xor gChunks[cur].words[i]) * 1099511628211'u64
    cur = gChunks[cur].next
  h

proc sbExtract*(sb: SparseBitset, dst: var openArray[uint32]): int32 =
  var cnt = 0'i32
  var cur = sb.head
  while cur >= 0:
    let baseBit = uint32(gChunks[cur].base) shl 8
    for wi in 0 ..< CHUNK_WORDS:
      var w = gChunks[cur].words[wi]
      let wordBase = baseBit + uint32(wi shl 6)
      while w != 0'u64:
        var b = 0'u32
        var t = w
        while (t and 1'u64) == 0'u64:
          t = t shr 1
          b += 1
        if cnt < int32(dst.len):
          dst[cnt] = wordBase + b
          cnt += 1
        w = w and (w - 1'u64)
    cur = gChunks[cur].next
  cnt
