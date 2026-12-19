const
  MaxSymbols* = 255
  EscCode* = 255'u8
  HashTableSize* = 2048 # power of 2
  PairHashSize = 8192

type
  FsstSymbol* = object
    word*: uint64
    len*: uint8

  HashSlot* = object
    prefix2*: uint16
    code*: uint16 # 0..254, or 0xFFFF = empty
    symLen*: uint8

  FsstTable* = object
    nSymbols*: int
    symbols*: array[MaxSymbols, FsstSymbol]
    byteCode*: array[256, uint16]   # 0..254 if 1-byte symbol exists, else 0xFFFF
    hashTab*: array[HashTableSize, HashSlot]
    # All symbols grouped by first byte for exact longest-match fallback on 2-byte collisions
    firstByteHead*: array[256, int16]
    nextSameFirst*: array[MaxSymbols, int16]

  PairSlot = object
    key: uint32 # (c1 shl 16) | c2 | 0x80000000
    count: uint32

  CandSym = object
    word: uint64
    len: uint8
    gain: uint64

proc readWordLe*(p: ptr UncheckedArray[uint8], avail: int): uint64 {.inline.} =
  var w = 0'u64
  let n = if avail < 8: avail else: 8
  for i in 0 ..< n:
    w = w or (uint64(p[i]) shl (i * 8))
  w

proc maskForLen*(L: int): uint64 {.inline.} =
  if L >= 8: 0xFFFFFFFFFFFFFFFF'u64
  elif L <= 0: 0'u64
  else: (1'u64 shl (L * 8)) - 1'u64

proc hashPrefix2(p2: uint16): int {.inline.} =
  var x = uint32(p2) * 0x9E3779B1'u32
  int((x xor (x shr 16)) and uint32(HashTableSize - 1))

proc rebuildLookup*(tbl: var FsstTable) =
  for i in 0 ..< 256:
    tbl.byteCode[i] = 0xFFFF'u16
    tbl.firstByteHead[i] = -1'i16
  for i in 0 ..< HashTableSize:
    tbl.hashTab[i].code = 0xFFFF'u16
  for i in 0 ..< MaxSymbols:
    tbl.nextSameFirst[i] = -1'i16

  # Symbols are expected sorted by descending length so longer matches appear first in linked lists
  var tail: array[256, int16]
  for i in 0 ..< 256: tail[i] = -1'i16

  for i in 0 ..< tbl.nSymbols:
    let sym = tbl.symbols[i]
    let b0 = int(sym.word and 0xFF'u64)
    if sym.len == 1'u8:
      if tbl.byteCode[b0] == 0xFFFF'u16:
        tbl.byteCode[b0] = uint16(i)
    else:
      let p2 = uint16(sym.word and 0xFFFF'u64)
      let h = hashPrefix2(p2)
      if tbl.hashTab[h].code == 0xFFFF'u16:
        tbl.hashTab[h] = HashSlot(prefix2: p2, code: uint16(i), symLen: sym.len)

    if tbl.firstByteHead[b0] == -1'i16:
      tbl.firstByteHead[b0] = int16(i)
    else:
      tbl.nextSameFirst[tail[b0]] = int16(i)
    tail[b0] = int16(i)

proc findLongestSymbol*(tbl: FsstTable, data: ptr UncheckedArray[uint8], pos, totalLen: int, outLen: var int): uint16 {.inline.} =
  let avail = totalLen - pos
  let b0 = data[pos]
  if avail >= 2:
    let p2 = uint16(data[pos]) or (uint16(data[pos + 1]) shl 8)
    let w = readWordLe(cast[ptr UncheckedArray[uint8]](addr data[pos]), avail)
    let slot = tbl.hashTab[hashPrefix2(p2)]
    if slot.code != 0xFFFF'u16 and slot.prefix2 == p2 and int(slot.symLen) <= avail:
      let m = maskForLen(int(slot.symLen))
      if (w and m) == tbl.symbols[int(slot.code)].word:
        outLen = int(slot.symLen)
        return slot.code
    # Fallback scan along firstByte chain (ordered longest-first)
    var idx = tbl.firstByteHead[int(b0)]
    while idx >= 0:
      let sym = tbl.symbols[int(idx)]
      if sym.len >= 2'u8 and int(sym.len) <= avail:
        let m = maskForLen(int(sym.len))
        if (w and m) == sym.word:
          outLen = int(sym.len)
          return uint16(idx)
      elif sym.len == 1'u8:
        break
      idx = tbl.nextSameFirst[int(idx)]

  let bc = tbl.byteCode[int(b0)]
  if bc != 0xFFFF'u16:
    outLen = 1
    return bc
  outLen = 1
  return uint16(EscCode)

proc hashPair(k: uint32): int {.inline.} =
  var x = k * 0x85EBCA6B'u32
  int((x xor (x shr 13)) and uint32(PairHashSize - 1))

proc trainFsstTable*(samples: seq[seq[uint8]]): FsstTable =
  # Seed generation 0 with the most frequent single bytes across samples
  var byteHist: array[256, uint32]
  for s in samples:
    for b in s:
      inc byteHist[int(b)]

  var initBytes: seq[tuple[b: uint8, cnt: uint32]] = @[]
  for b in 0 ..< 256:
    if byteHist[b] > 0'u32:
      initBytes.add((uint8(b), byteHist[b]))

  # Insertion sort descending by frequency
  for i in 1 ..< initBytes.len:
    let cur = initBytes[i]
    var j = i - 1
    while j >= 0 and initBytes[j].cnt < cur.cnt:
      initBytes[j + 1] = initBytes[j]
      dec j
    initBytes[j + 1] = cur

  var tbl: FsstTable
  tbl.nSymbols = if initBytes.len < MaxSymbols: initBytes.len else: MaxSymbols
  for i in 0 ..< tbl.nSymbols:
    tbl.symbols[i] = FsstSymbol(word: uint64(initBytes[i].b), len: 1'u8)
  rebuildLookup(tbl)

  var count1: array[512, uint32]
  var pairTab = newSeq[PairSlot](PairHashSize)
  var cands = newSeqOfCap[CandSym](4096)
  var picked = newSeqOfCap[FsstSymbol](MaxSymbols)

  # 5 training generations
  for gen in 0 ..< 5:
    cands.setLen(0)
    picked.setLen(0)
    for i in 0 ..< 512: count1[i] = 0'u32
    for i in 0 ..< PairHashSize:
      pairTab[i].key = 0'u32
      pairTab[i].count = 0'u32

    for s in samples:
      if s.len == 0: continue
      let p = cast[ptr UncheckedArray[uint8]](unsafeAddr s[0])
      var pos = 0
      var prevCode = -1
      while pos < s.len:
        var mlen = 1
        let code = findLongestSymbol(tbl, p, pos, s.len, mlen)
        let pseudo = if code == uint16(EscCode): 256 + int(s[pos]) else: int(code)
        inc count1[pseudo]
        if prevCode >= 0:
          let pk = (uint32(prevCode) shl 16) or uint32(pseudo) or 0x80000000'u32
          var h = hashPair(pk)
          for probe in 0 ..< 16:
            let slotIdx = (h + probe) and (PairHashSize - 1)
            if pairTab[slotIdx].key == 0'u32:
              pairTab[slotIdx].key = pk
              pairTab[slotIdx].count = 1'u32
              break
            elif pairTab[slotIdx].key == pk:
              inc pairTab[slotIdx].count
              break
        prevCode = pseudo
        pos += mlen

    var cands: seq[CandSym] = @[]
    # 1. Existing multi-byte symbols & single literal bytes
    for i in 0 ..< tbl.nSymbols:
      if count1[i] > 0'u32:
        let sym = tbl.symbols[i]
        if sym.len >= 2'u8:
          let gain = uint64(count1[i]) * uint64(int(sym.len) - 1)
          cands.add(CandSym(word: sym.word, len: sym.len, gain: gain))

    # 2. Pairwise symbol concatenations (up to 8 bytes)
    for slot in pairTab:
      if slot.key != 0'u32 and slot.count >= 2'u32:
        let c1 = int((slot.key shr 16) and 0x1FF'u32)
        let c2 = int(slot.key and 0x1FF'u32)
        let w1 = if c1 >= 256: uint64(c1 - 256) else: tbl.symbols[c1].word
        let l1 = if c1 >= 256: 1 else: int(tbl.symbols[c1].len)
        let w2 = if c2 >= 256: uint64(c2 - 256) else: tbl.symbols[c2].word
        let l2 = if c2 >= 256: 1 else: int(tbl.symbols[c2].len)
        if l1 + l2 <= 8:
          let merged = w1 or (w2 shl (l1 * 8))
          let totalL = l1 + l2
          let gain = uint64(slot.count) * uint64(totalL - 1)
          cands.add(CandSym(word: merged, len: uint8(totalL), gain: gain))

    # Sort multi-byte candidates descending by byte-saving gain
    for i in 1 ..< cands.len:
      let cur = cands[i]
      var j = i - 1
      while j >= 0 and cands[j].gain < cur.gain:
        cands[j + 1] = cands[j]
        dec j
      cands[j + 1] = cur

    # Preserve frequent single-byte alphabet (up to 96 bytes) so escape overhead stays near zero,
    # and fill all remaining slots up to MaxSymbols (255) with top 2..8-byte symbols.
    let singleKeep = if initBytes.len <= 96: initBytes.len else: 96
    let multiCap = MaxSymbols - singleKeep

    picked.setLen(0)
    for c in cands:
      if picked.len >= multiCap: break
      var dup = false
      for p in picked:
        if p.len == c.len and p.word == c.word:
          dup = true
          break
      if not dup:
        picked.add(FsstSymbol(word: c.word, len: c.len))

    for i in 0 ..< singleKeep:
      if picked.len >= MaxSymbols: break
      picked.add(FsstSymbol(word: uint64(initBytes[i].b), len: 1'u8))

    # Sort picked symbols by descending length for longest-first matching
    for i in 1 ..< picked.len:
      let cur = picked[i]
      var j = i - 1
      while j >= 0 and picked[j].len < cur.len:
        picked[j + 1] = picked[j]
        dec j
      picked[j + 1] = cur

    tbl.nSymbols = picked.len
    for i in 0 ..< picked.len:
      tbl.symbols[i] = picked[i]
    rebuildLookup(tbl)

  tbl
