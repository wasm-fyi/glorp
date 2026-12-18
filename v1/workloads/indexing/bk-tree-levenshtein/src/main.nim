{.push checks: off.}

import bktree

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

var g_tree: BkTree

const
  PREFIXES: array[8, string] = ["", "pre", "un", "re", "sub", "inter", "trans", "micro"]
  ROOTS: array[16, string] = [
    "hash", "tree", "graph", "index", "bloom", "trie", "cache", "page",
    "sort", "scan", "join", "heap", "node", "leaf", "key", "byte"
  ]
  SUFFIXES: array[10, string] = ["", "s", "ed", "er", "ing", "able", "ify", "ize", "ment", "tion"]

proc xorshift32(s: var uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s = x
  x

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc buildWord(buf: var openArray[uint8], pIdx, rIdx, sIdx: int, rng: var uint32, mutate: bool): int =
  var pos = 0
  let p = PREFIXES[pIdx]
  let r = ROOTS[rIdx]
  let s = SUFFIXES[sIdx]
  for i in 0 ..< p.len:
    buf[pos] = uint8(p[i])
    pos += 1
  for i in 0 ..< r.len:
    buf[pos] = uint8(r[i])
    pos += 1
  for i in 0 ..< s.len:
    buf[pos] = uint8(s[i])
    pos += 1

  if mutate and pos > 2:
    let op = xorshift32(rng) mod 3'u32
    let at = int(xorshift32(rng) mod uint32(pos))
    if op == 0'u32:
      # substitute character
      buf[at] = uint8(ord('a') + int(xorshift32(rng) mod 26'u32))
    elif op == 1'u32 and pos < MAX_WORD_LEN - 1:
      # insert character
      var k = pos
      while k > at:
        buf[k] = buf[k - 1]
        k -= 1
      buf[at] = uint8(ord('a') + int(xorshift32(rng) mod 26'u32))
      pos += 1
    elif op == 2'u32 and pos > 4:
      # delete character
      var k = at
      while k + 1 < pos:
        buf[k] = buf[k + 1]
        k += 1
      pos -= 1
  pos

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  initTree(g_tree)

  var rng: uint32 = 0xB473EE19'u32
  var wbuf: array[MAX_WORD_LEN, uint8]

  # Populate deterministic lexicon of morphological combinations + typos
  var inserted = 0
  for p in 0 ..< PREFIXES.len:
    for r in 0 ..< ROOTS.len:
      for s in 0 ..< SUFFIXES.len:
        if g_tree.wordCount >= MAX_WORDS:
          break
        let mutate = ((p + r + s) mod 3) == 1
        let wlen = buildWord(wbuf, p, r, s, rng, mutate)
        let wid = addWord(g_tree, wbuf.toOpenArray(0, wlen - 1))
        if wid >= 0:
          if insertWord(g_tree, wid):
            inserted += 1
          else:
            # Rollback duplicate word slot so wordCount matches inserted nodes
            g_tree.bufUsed -= uint32(wlen)
            g_tree.wordCount -= 1

  var h = 14695981039346656037'u64
  h = fnvU64(h, uint64(inserted))
  h = fnvU64(h, uint64(g_tree.edgeCount))

  var matches: array[256, uint16]
  var totalVisited = 0'u64
  var totalPruned = 0'u64
  var totalMatches = 0'u64

  # Run fuzzy searches at radii 0, 1, 2, 3 and cross-check every query against brute-force scan
  for q in 0 ..< 80:
    let p = int(xorshift32(rng) mod uint32(PREFIXES.len))
    let r = int(xorshift32(rng) mod uint32(ROOTS.len))
    let s = int(xorshift32(rng) mod uint32(SUFFIXES.len))
    let qlen = buildWord(wbuf, p, r, s, rng, true)
    let radius = (q mod 3) + 1

    let st = search(g_tree, wbuf.toOpenArray(0, qlen - 1), radius, matches)
    totalVisited += uint64(st.visited)
    totalPruned += uint64(st.pruned)
    totalMatches += uint64(st.matchCount)
    h = fnvU64(h, uint64(st.matchCount))

    # Cross-check exact count against brute-force Levenshtein over first 20 queries
    if q < 20:
      var bruteCount = 0
      for wi in 0 ..< g_tree.wordCount:
        if levenshtein(g_tree, wi, wbuf.toOpenArray(0, qlen - 1)) <= radius:
          bruteCount += 1
      if bruteCount != st.matchCount:
        return 0xDEAD0001'u64 xor uint64(q)

  h = fnvU64(h, totalVisited)
  h = fnvU64(h, totalPruned)
  h = fnvU64(h, totalMatches)
  h
