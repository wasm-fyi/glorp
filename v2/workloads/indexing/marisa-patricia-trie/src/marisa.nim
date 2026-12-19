{.compile: "simd_louds.c".}

proc glorp_heap_reset*() {.importc.}
proc marisa_simd_popcount*(words: ptr uint64, wordCount: uint32): uint32 {.importc.}
proc marisa_simd_lcp*(a: ptr uint8, alen: uint32, b: ptr uint8, blen: uint32): uint32 {.importc.}

const
  SuperblockWords* = 8'u32
  MaxLevels* = 3

type
  BitVec* = object
    words*: seq[uint64]
    superRank1*: seq[uint32]
    numBits*: uint32
    numWords*: uint32
    numSuperblocks*: uint32

  FlatTail* = object
    off*: uint32
    len*: uint32

  MarisaLayer* = object
    louds*: BitVec
    isTerminal*: BitVec
    linkFlags*: BitVec
    bases*: seq[uint8]
    tailIds*: seq[uint32]       # For linkFlags[node]==1: keyId in next layer (or index into flatTails)
    numNodes*: uint32
    numTerminals*: uint32

  MarisaTrie* = object
    layers*: seq[MarisaLayer]
    flatTailBytes*: seq[uint8]
    flatTails*: seq[FlatTail]

  BuildKey* = object
    data*: string
    origIdx*: uint32

  BfsRange = object
    lo: uint32
    hi: uint32
    prefixLen: uint32

  PendingLink = object
    nodeId: uint32
    tailStr: string

proc popcnt64(x: uint64): uint32 {.inline.} =
  let lo = uint32(x and 0xFFFFFFFF'u64)
  let hi = uint32(x shr 32)
  # Clang lowers __builtin_popcount to i32.popcnt
  proc c_popcnt(v: uint32): uint32 {.importc: "__builtin_popcount", nodecl.}
  c_popcnt(lo) + c_popcnt(hi)

proc ctz64(x: uint64): uint32 {.inline.} =
  proc c_ctzll(v: uint64): uint32 {.importc: "__builtin_ctzll", nodecl.}
  c_ctzll(x)

proc buildBitVec*(rawWords: seq[uint64], numBits: uint32): BitVec =
  result.numBits = numBits
  result.numWords = max(1'u32, (numBits + 63'u32) shr 6)
  let numSb = (result.numWords + SuperblockWords - 1'u32) div SuperblockWords
  let allocWords = numSb * SuperblockWords
  result.words = newSeq[uint64](int(allocWords))
  for i in 0 ..< min(rawWords.len, int(result.numWords)):
    result.words[i] = rawWords[i]
  result.numSuperblocks = numSb
  result.superRank1 = newSeq[uint32](int(numSb + 1'u32))

  var cum = 0'u32
  for sb in 0'u32 ..< numSb:
    result.superRank1[int(sb)] = cum
    cum += marisa_simd_popcount(addr result.words[int(sb * SuperblockWords)], SuperblockWords)
  result.superRank1[int(numSb)] = cum

proc getBit*(bv: BitVec, pos: uint32): bool {.inline.} =
  ((bv.words[int(pos shr 6)] shr (pos and 63'u32)) and 1'u64) != 0'u64

proc rank1*(bv: BitVec, pos: uint32): uint32 =
  let wIdx = pos shr 6
  let sb = wIdx shr 3
  var r = bv.superRank1[int(sb)]
  let sbStart = sb shl 3
  for w in sbStart ..< wIdx:
    r += popcnt64(bv.words[int(w)])
  let bitOff = pos and 63'u32
  let mask = if bitOff == 63'u32: not 0'u64 else: (1'u64 shl (bitOff + 1'u32)) - 1'u64
  r += popcnt64(bv.words[int(wIdx)] and mask)
  r

proc rank0*(bv: BitVec, pos: uint32): uint32 {.inline.} =
  (pos + 1'u32) - rank1(bv, pos)

proc select1*(bv: BitVec, k: uint32): uint32 =
  var lo = 0'u32
  var hi = bv.numSuperblocks
  while lo + 1'u32 < hi:
    let mid = (lo + hi) shr 1
    if bv.superRank1[int(mid)] < k:
      lo = mid
    else:
      hi = mid
  var rem = k - bv.superRank1[int(lo)]
  var w = lo shl 3
  let endW = min(bv.numWords, w + SuperblockWords)
  while w < endW:
    let c = popcnt64(bv.words[int(w)])
    if rem <= c:
      break
    rem -= c
    w += 1'u32
  var word = bv.words[int(w)]
  while rem > 1'u32:
    word = word and (word - 1'u64)
    rem -= 1'u32
  (w shl 6) + ctz64(word)

proc select0*(bv: BitVec, k: uint32): uint32 =
  var lo = 0'u32
  var hi = bv.numSuperblocks
  while lo + 1'u32 < hi:
    let mid = (lo + hi) shr 1
    let zerosBefore = (mid shl 9) - bv.superRank1[int(mid)]
    if zerosBefore < k:
      lo = mid
    else:
      hi = mid
  let zerosInPrefix = (lo shl 9) - bv.superRank1[int(lo)]
  var rem = k - zerosInPrefix
  var w = lo shl 3
  let endW = min(bv.numWords, w + SuperblockWords)
  while w < endW:
    let c0 = 64'u32 - popcnt64(bv.words[int(w)])
    if rem <= c0:
      break
    rem -= c0
    w += 1'u32
  var zword = not bv.words[int(w)]
  while rem > 1'u32:
    zword = zword and (zword - 1'u64)
    rem -= 1'u32
  (w shl 6) + ctz64(zword)

proc pushBit(words: var seq[uint64], bitLen: var uint32, val: bool) {.inline.} =
  let wIdx = int(bitLen shr 6)
  if wIdx >= words.len:
    words.add(0'u64)
  if val:
    words[wIdx] = words[wIdx] or (1'u64 shl (bitLen and 63'u32))
  bitLen += 1'u32

proc setBit(words: var seq[uint64], pos: uint32) {.inline.} =
  let wIdx = int(pos shr 6)
  while wIdx >= words.len:
    words.add(0'u64)
  words[wIdx] = words[wIdx] or (1'u64 shl (pos and 63'u32))

proc sortAndDedupStrings(items: var seq[string]) =
  # Insertion + shell-style sort for small/medium deterministic sets
  var gap = items.len div 2
  while gap > 0:
    for i in gap ..< items.len:
      let temp = items[i]
      var j = i
      while j >= gap and items[j - gap] > temp:
        items[j] = items[j - gap]
        j -= gap
      items[j] = temp
    gap = gap div 2
  var w = 0
  for i in 0 ..< items.len:
    if w == 0 or items[w - 1] != items[i]:
      items[w] = items[i]
      w += 1
  items.setLen(w)

proc sortBuildKeys*(items: var seq[BuildKey]) =
  var gap = items.len div 2
  while gap > 0:
    for i in gap ..< items.len:
      let temp = items[i]
      var j = i
      while j >= gap and items[j - gap].data > temp.data:
        items[j] = items[j - gap]
        j -= gap
      items[j] = temp
    gap = gap div 2
  var w = 0
  for i in 0 ..< items.len:
    if w == 0 or items[w - 1].data != items[i].data:
      items[w] = items[i]
      w += 1
  items.setLen(w)

proc findChild(layer: MarisaLayer, nodeId: uint32, ch: uint8): uint32 =
  let startPos = select0(layer.louds, nodeId) + 1'u32
  let endPos = select0(layer.louds, nodeId + 1'u32)
  let count = endPos - startPos
  if count == 0'u32:
    return 0'u32
  let firstChild = startPos + 1'u32 - nodeId
  var lo = 0'u32
  var hi = count
  while lo < hi:
    let mid = (lo + hi) shr 1
    let b = layer.bases[int(firstChild + mid)]
    if b < ch:
      lo = mid + 1'u32
    elif b > ch:
      hi = mid
    else:
      return firstChild + mid
  0'u32

proc parentNode(layer: MarisaLayer, nodeId: uint32): uint32 {.inline.} =
  if nodeId <= 1'u32:
    return 0'u32
  let pos = select1(layer.louds, nodeId)
  rank0(layer.louds, pos)

proc reconstructTailInto*(trie: MarisaTrie, layerIdx: int, keyId: uint32, buf: var array[256, uint8], cursor: var int) =
  let layer = trie.layers[layerIdx]
  var cur = select1(layer.isTerminal, keyId + 1'u32)
  while cur > 1'u32:
    if getBit(layer.linkFlags, cur):
      let linkIdx = rank1(layer.linkFlags, cur) - 1'u32
      let tid = layer.tailIds[int(linkIdx)]
      if layerIdx + 1 < trie.layers.len:
        reconstructTailInto(trie, layerIdx + 1, tid, buf, cursor)
      else:
        let ft = trie.flatTails[int(tid)]
        var k = int(ft.len)
        while k > 0:
          k -= 1
          cursor -= 1
          buf[cursor] = trie.flatTailBytes[int(ft.off) + k]
    cursor -= 1
    buf[cursor] = layer.bases[int(cur)]
    cur = parentNode(layer, cur)

proc lookupInLayer*(trie: MarisaTrie, layerIdx: int, keyPtr: ptr uint8, keyLen: uint32): int32 =
  let layer = trie.layers[layerIdx]
  var cur = 1'u32
  var pos = 0'u32
  var tailBuf: array[256, uint8]
  while pos < keyLen:
    let ch = cast[ptr UncheckedArray[uint8]](keyPtr)[int(pos)]
    let child = findChild(layer, cur, ch)
    if child == 0'u32:
      return -1'i32
    pos += 1'u32
    if getBit(layer.linkFlags, child):
      let linkIdx = rank1(layer.linkFlags, child) - 1'u32
      let tid = layer.tailIds[int(linkIdx)]
      var tCursor = 256
      if layerIdx + 1 < trie.layers.len:
        reconstructTailInto(trie, layerIdx + 1, tid, tailBuf, tCursor)
      else:
        let ft = trie.flatTails[int(tid)]
        var k = int(ft.len)
        while k > 0:
          k -= 1
          tCursor -= 1
          tailBuf[tCursor] = trie.flatTailBytes[int(ft.off) + k]
      let tLen = uint32(256 - tCursor)
      if pos + tLen > keyLen:
        return -1'i32
      let remPtr = cast[ptr uint8](cast[uint](keyPtr) + uint(pos))
      let matched = marisa_simd_lcp(addr tailBuf[tCursor], tLen, remPtr, keyLen - pos)
      if matched != tLen:
        return -1'i32
      pos += tLen
    cur = child
  if not getBit(layer.isTerminal, cur):
    return -1'i32
  int32(rank1(layer.isTerminal, cur) - 1'u32)

proc lookup*(trie: MarisaTrie, key: string): int32 =
  if key.len == 0:
    if getBit(trie.layers[0].isTerminal, 1'u32):
      return 0'i32
    return -1'i32
  lookupInLayer(trie, 0, cast[ptr uint8](unsafeAddr key[0]), uint32(key.len))

proc reverseLookup*(trie: MarisaTrie, keyId: uint32): string =
  var buf: array[256, uint8]
  var cursor = 256
  reconstructTailInto(trie, 0, keyId, buf, cursor)
  let n = 256 - cursor
  result = newString(n)
  for i in 0 ..< n:
    result[i] = char(buf[cursor + i])

proc commonPrefixSearch*(trie: MarisaTrie, query: string): seq[tuple[keyId: uint32, len: uint32]] =
  let layer = trie.layers[0]
  var cur = 1'u32
  var pos = 0'u32
  let keyLen = uint32(query.len)
  let keyPtr = if keyLen > 0: cast[ptr uint8](unsafeAddr query[0]) else: nil
  var tailBuf: array[256, uint8]
  if getBit(layer.isTerminal, cur):
    result.add((rank1(layer.isTerminal, cur) - 1'u32, 0'u32))
  while pos < keyLen:
    let ch = uint8(query[int(pos)])
    let child = findChild(layer, cur, ch)
    if child == 0'u32:
      break
    pos += 1'u32
    if getBit(layer.linkFlags, child):
      let linkIdx = rank1(layer.linkFlags, child) - 1'u32
      let tid = layer.tailIds[int(linkIdx)]
      var tCursor = 256
      if 1 < trie.layers.len:
        reconstructTailInto(trie, 1, tid, tailBuf, tCursor)
      else:
        let ft = trie.flatTails[int(tid)]
        var k = int(ft.len)
        while k > 0:
          k -= 1
          tCursor -= 1
          tailBuf[tCursor] = trie.flatTailBytes[int(ft.off) + k]
      let tLen = uint32(256 - tCursor)
      if pos + tLen > keyLen:
        break
      let remPtr = cast[ptr uint8](cast[uint](keyPtr) + uint(pos))
      let matched = marisa_simd_lcp(addr tailBuf[tCursor], tLen, remPtr, keyLen - pos)
      if matched != tLen:
        break
      pos += tLen
    cur = child
    if getBit(layer.isTerminal, cur):
      result.add((rank1(layer.isTerminal, cur) - 1'u32, pos))

proc predictiveSearch*(trie: MarisaTrie, prefix: string): seq[uint32] =
  let layer = trie.layers[0]
  var cur = 1'u32
  var pos = 0'u32
  let pLen = uint32(prefix.len)
  let pPtr = if pLen > 0: cast[ptr uint8](unsafeAddr prefix[0]) else: nil
  var tailBuf: array[256, uint8]
  while pos < pLen:
    let ch = uint8(prefix[int(pos)])
    let child = findChild(layer, cur, ch)
    if child == 0'u32:
      return @[]
    pos += 1'u32
    if getBit(layer.linkFlags, child):
      let linkIdx = rank1(layer.linkFlags, child) - 1'u32
      let tid = layer.tailIds[int(linkIdx)]
      var tCursor = 256
      if 1 < trie.layers.len:
        reconstructTailInto(trie, 1, tid, tailBuf, tCursor)
      else:
        let ft = trie.flatTails[int(tid)]
        var k = int(ft.len)
        while k > 0:
          k -= 1
          tCursor -= 1
          tailBuf[tCursor] = trie.flatTailBytes[int(ft.off) + k]
      let tLen = uint32(256 - tCursor)
      let rem = pLen - pos
      let cmpLen = min(tLen, rem)
      let remPtr = cast[ptr uint8](cast[uint](pPtr) + uint(pos))
      let matched = marisa_simd_lcp(addr tailBuf[tCursor], cmpLen, remPtr, cmpLen)
      if matched != cmpLen:
        return @[]
      pos += cmpLen
    cur = child

  var stack = @[cur]
  while stack.len > 0:
    let u = stack.pop()
    if getBit(layer.isTerminal, u):
      result.add(rank1(layer.isTerminal, u) - 1'u32)
    let startPos = select0(layer.louds, u) + 1'u32
    let endPos = select0(layer.louds, u + 1'u32)
    let cnt = endPos - startPos
    if cnt > 0'u32:
      let firstChild = startPos + 1'u32 - u
      var c = int(cnt) - 1
      while c >= 0:
        stack.add(firstChild + uint32(c))
        c -= 1

proc buildLayerRecursive(trie: var MarisaTrie, depth: int, sortedKeys: seq[string]) =
  var rawLouds: seq[uint64] = @[]
  var rawTerm: seq[uint64] = @[]
  var rawLinks: seq[uint64] = @[]
  var bases: seq[uint8] = @[0'u8, 0'u8] # 1-based nodeId: index 0 unused, index 1 root
  var pendingLinks: seq[PendingLink] = @[]

  var loudsBitLen = 0'u32
  # Super-root: 10
  pushBit(rawLouds, loudsBitLen, true)
  pushBit(rawLouds, loudsBitLen, false)

  var queue: seq[BfsRange] = @[BfsRange(lo: 0'u32, hi: uint32(sortedKeys.len), prefixLen: 0'u32)]
  var qHead = 0
  var nodeCount = 1'u32
  var termCount = 0'u32

  while qHead < queue.len:
    let cur = queue[qHead]
    qHead += 1
    let nodeId = uint32(qHead)
    var idx = cur.lo

    if idx < cur.hi and uint32(sortedKeys[int(idx)].len) == cur.prefixLen:
      setBit(rawTerm, nodeId)
      termCount += 1'u32
      idx += 1'u32

    while idx < cur.hi:
      let ch = uint8(sortedKeys[int(idx)][int(cur.prefixLen)])
      let gStart = idx
      idx += 1'u32
      while idx < cur.hi and uint8(sortedKeys[int(idx)][int(cur.prefixLen)]) == ch:
        idx += 1'u32

      # PATRICIA Longest Common Prefix across [gStart .. idx) from cur.prefixLen
      let firstStr = sortedKeys[int(gStart)]
      let lastStr = sortedKeys[int(idx - 1'u32)]
      let lcp = marisa_simd_lcp(
        cast[ptr uint8](cast[uint](unsafeAddr firstStr[0]) + uint(cur.prefixLen)),
        uint32(firstStr.len) - cur.prefixLen,
        cast[ptr uint8](cast[uint](unsafeAddr lastStr[0]) + uint(cur.prefixLen)),
        uint32(lastStr.len) - cur.prefixLen
      )

      nodeCount += 1'u32
      bases.add(ch)
      if lcp > 1'u32:
        setBit(rawLinks, nodeCount)
        let tailStr = firstStr[int(cur.prefixLen + 1'u32) ..< int(cur.prefixLen + lcp)]
        pendingLinks.add(PendingLink(nodeId: nodeCount, tailStr: tailStr))

      pushBit(rawLouds, loudsBitLen, true)
      queue.add(BfsRange(lo: gStart, hi: idx, prefixLen: cur.prefixLen + lcp))

    pushBit(rawLouds, loudsBitLen, false)

  var layer: MarisaLayer
  layer.louds = buildBitVec(rawLouds, loudsBitLen)
  layer.isTerminal = buildBitVec(rawTerm, nodeCount + 1'u32)
  layer.linkFlags = buildBitVec(rawLinks, nodeCount + 1'u32)
  layer.bases = bases
  layer.numNodes = nodeCount
  layer.numTerminals = termCount
  layer.tailIds = newSeq[uint32](pendingLinks.len)

  let layerIdx = trie.layers.len
  trie.layers.add(layer)

  if pendingLinks.len > 0:
    if depth + 1 < MaxLevels:
      var uniqueTails: seq[string] = newSeq[string](pendingLinks.len)
      for i in 0 ..< pendingLinks.len:
        uniqueTails[i] = pendingLinks[i].tailStr
      sortAndDedupStrings(uniqueTails)
      buildLayerRecursive(trie, depth + 1, uniqueTails)
      for i in 0 ..< pendingLinks.len:
        let ts = pendingLinks[i].tailStr
        let tid = lookupInLayer(trie, layerIdx + 1, cast[ptr uint8](unsafeAddr ts[0]), uint32(ts.len))
        trie.layers[layerIdx].tailIds[i] = uint32(tid)
    else:
      var uniqueTails: seq[string] = newSeq[string](pendingLinks.len)
      for i in 0 ..< pendingLinks.len:
        uniqueTails[i] = pendingLinks[i].tailStr
      sortAndDedupStrings(uniqueTails)
      var flatOffsets = newSeq[uint32](uniqueTails.len)
      for i in 0 ..< uniqueTails.len:
        let off = uint32(trie.flatTailBytes.len)
        for ch in uniqueTails[i]:
          trie.flatTailBytes.add(uint8(ch))
        flatOffsets[i] = uint32(trie.flatTails.len)
        trie.flatTails.add(FlatTail(off: off, len: uint32(uniqueTails[i].len)))
      for i in 0 ..< pendingLinks.len:
        let ts = pendingLinks[i].tailStr
        # Binary search in uniqueTails
        var lo = 0
        var hi = uniqueTails.len
        while lo < hi:
          let mid = (lo + hi) shr 1
          if uniqueTails[mid] < ts:
            lo = mid + 1
          elif uniqueTails[mid] > ts:
            hi = mid
          else:
            trie.layers[layerIdx].tailIds[i] = flatOffsets[mid]
            break

proc buildMarisaTrie*(rawKeys: seq[string]): MarisaTrie =
  var keys = rawKeys
  sortAndDedupStrings(keys)
  result.layers = @[]
  result.flatTailBytes = @[]
  result.flatTails = @[]
  buildLayerRecursive(result, 0, keys)
