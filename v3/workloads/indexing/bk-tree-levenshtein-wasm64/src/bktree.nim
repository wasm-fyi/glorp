{.push checks: off.}

const
  MAX_WORDS* = 1280
  MAX_WORD_LEN* = 24
  MAX_EDGES* = 4096
  NULL_IDX* = 0xFFFF'u16

type
  WordSpan* = object
    off*: uint32
    len*: uint8

  BkEdge* = object
    dist*: uint8
    child*: uint16
    next*: uint16

  BkNode* = object
    wordIdx*: uint16
    firstEdge*: uint16

  BkTree* = object
    words*: array[MAX_WORDS, WordSpan]
    wordBuf*: array[MAX_WORDS * MAX_WORD_LEN, uint8]
    bufUsed*: uint32
    wordCount*: int
    nodes*: array[MAX_WORDS, BkNode]
    nodeCount*: int
    edges*: array[MAX_EDGES, BkEdge]
    edgeCount*: int

  SearchStats* = object
    matchCount*: int
    visited*: int
    pruned*: int
    checksum*: uint64

proc initTree*(t: var BkTree) =
  t.bufUsed = 0'u32
  t.wordCount = 0
  t.nodeCount = 0
  t.edgeCount = 0

proc addWord*(t: var BkTree, w: openArray[uint8]): int =
  if t.wordCount >= MAX_WORDS or w.len == 0 or w.len > MAX_WORD_LEN:
    return -1
  if int(t.bufUsed) + w.len > t.wordBuf.len:
    return -1
  let idx = t.wordCount
  t.words[idx] = WordSpan(off: t.bufUsed, len: uint8(w.len))
  for i in 0 ..< w.len:
    t.wordBuf[int(t.bufUsed) + i] = w[i]
  t.bufUsed += uint32(w.len)
  t.wordCount += 1
  idx

proc levenshtein*(t: BkTree, aIdx: int, b: openArray[uint8]): int =
  let sa = t.words[aIdx]
  let n = int(sa.len)
  let m = b.len
  if n == 0: return m
  if m == 0: return n
  let aOff = int(sa.off)

  var prev: array[MAX_WORD_LEN + 1, uint8]
  var curr: array[MAX_WORD_LEN + 1, uint8]
  for j in 0 .. m:
    prev[j] = uint8(j)

  for i in 1 .. n:
    curr[0] = uint8(i)
    let ac = t.wordBuf[aOff + i - 1]
    for j in 1 .. m:
      let cost = if ac == b[j - 1]: 0'u8 else: 1'u8
      var best = prev[j] + 1'u8
      let ins = curr[j - 1] + 1'u8
      if ins < best: best = ins
      let sub = prev[j - 1] + cost
      if sub < best: best = sub
      curr[j] = best
    for j in 0 .. m:
      prev[j] = curr[j]
  int(prev[m])

proc levenshteinWords*(t: BkTree, aIdx: int, bIdx: int): int {.inline.} =
  let sb = t.words[bIdx]
  levenshtein(t, aIdx, t.wordBuf.toOpenArray(int(sb.off), int(sb.off) + int(sb.len) - 1))

proc allocNode(t: var BkTree, wordIdx: uint16): uint16 =
  let nid = uint16(t.nodeCount)
  t.nodes[int(nid)] = BkNode(wordIdx: wordIdx, firstEdge: NULL_IDX)
  t.nodeCount += 1
  nid

proc insertWord*(t: var BkTree, wordIdx: int): bool =
  if t.nodeCount == 0:
    discard allocNode(t, uint16(wordIdx))
    return true

  var cur = 0'u16
  while true:
    let d = levenshteinWords(t, int(t.nodes[int(cur)].wordIdx), wordIdx)
    if d == 0:
      return false # duplicate word
    var e = t.nodes[int(cur)].firstEdge
    var found = false
    while e != NULL_IDX:
      if int(t.edges[int(e)].dist) == d:
        cur = t.edges[int(e)].child
        found = true
        break
      e = t.edges[int(e)].next
    if not found:
      if t.nodeCount >= MAX_WORDS or t.edgeCount >= MAX_EDGES:
        return false
      let childId = allocNode(t, uint16(wordIdx))
      let eid = uint16(t.edgeCount)
      t.edges[int(eid)] = BkEdge(
        dist: uint8(d),
        child: childId,
        next: t.nodes[int(cur)].firstEdge
      )
      t.nodes[int(cur)].firstEdge = eid
      t.edgeCount += 1
      return true

proc search*(t: BkTree, query: openArray[uint8], maxDist: int,
             outMatches: var openArray[uint16]): SearchStats =
  var stats = SearchStats(matchCount: 0, visited: 0, pruned: 0, checksum: 14695981039346656037'u64)
  if t.nodeCount == 0:
    return stats

  var stack: array[MAX_WORDS, uint16]
  var sp = 0
  stack[sp] = 0'u16
  sp += 1

  while sp > 0:
    sp -= 1
    let nid = stack[sp]
    stats.visited += 1
    let wIdx = int(t.nodes[int(nid)].wordIdx)
    let d = levenshtein(t, wIdx, query)
    if d <= maxDist:
      if stats.matchCount < outMatches.len:
        outMatches[stats.matchCount] = uint16(wIdx)
      stats.matchCount += 1
      stats.checksum = (stats.checksum xor (uint64(wIdx) or (uint64(d) shl 16))) * 1099511628211'u64

    let lo = d - maxDist
    let hi = d + maxDist
    var e = t.nodes[int(nid)].firstEdge
    while e != NULL_IDX:
      let ed = int(t.edges[int(e)].dist)
      if ed >= lo and ed <= hi:
        stack[sp] = t.edges[int(e)].child
        sp += 1
      else:
        stats.pruned += 1
      e = t.edges[int(e)].next
  stats
