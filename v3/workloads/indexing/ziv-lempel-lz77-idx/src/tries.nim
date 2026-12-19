# Compressed Phrase Tries (RevTrie over reversed phrases, SuffTrie over post-phrase suffixes)

import lz77_parse

type
  TrieEdge* = object
    ch*: uint8
    child*: int32

  TrieNode* = object
    # Edge label in source buffer `text` (for RevTrie: reversed slice [edgeStart .. edgeStart + edgeLen) in reverse;
    # for SuffTrie: forward slice [edgeStart .. edgeStart + edgeLen))
    edgeStart*: int32
    edgeLen*: int32
    # Leaf phrase ID if >= 0 (only leaves or split markers if needed; in our index, every phrase string is distinct/terminated!)
    phraseId*: int32
    # Euler-tour rank interval [dfsL, dfsR) over leaf ranks
    dfsL*: int32
    dfsR*: int32
    firstEdge*: int32
    edgeCount*: int16

  PhraseTrie* = object
    isRev*: bool
    text*: ptr UncheckedArray[uint8]
    textLen*: int32
    nodes*: ptr UncheckedArray[TrieNode]
    nodeCount*: int32
    nodeCap*: int32
    edges*: ptr UncheckedArray[TrieEdge] # simple linked list via TrieNode? Actually dynamic array per node via child linked list!
    # Linked-list children per node for O(1) edge insertion with zero reallocation!
    nextSib*: ptr UncheckedArray[int32]
    firstChild*: ptr UncheckedArray[int32]
    leafRanks*: ptr UncheckedArray[int32] # phraseId -> DFS rank
    rankToPhrase*: ptr UncheckedArray[int32] # DFS rank -> phraseId
    curRank*: int32

proc allocNode(t: var PhraseTrie, eStart, eLen, pid: int32): int32 =
  if t.nodeCount >= t.nodeCap:
    return -1
  let id = t.nodeCount
  inc t.nodeCount
  t.nodes[id] = TrieNode(
    edgeStart: eStart,
    edgeLen: eLen,
    phraseId: pid,
    dfsL: 0,
    dfsR: 0,
    firstEdge: -1,
    edgeCount: 0
  )
  t.firstChild[id] = -1
  t.nextSib[id] = -1
  id

proc charAt(t: PhraseTrie, pos: int32): uint8 {.inline.} =
  t.text[pos]

proc insertString(t: var PhraseTrie, strStart: int32, strLen: int32, pid: int32) =
  var cur: int32 = 0
  var off: int32 = 0
  while off < strLen:
    let ch = if t.isRev: t.text[strStart - off] else: t.text[strStart + off]
    # Find child starting with `ch`
    var prevCh: int32 = -1
    var child = t.firstChild[cur]
    while child >= 0:
      let c0 = t.text[t.nodes[child].edgeStart]
      if c0 == ch:
        break
      prevCh = child
      child = t.nextSib[child]

    if child < 0:
      # Insert new leaf directly!
      let eStart = if t.isRev: strStart - off else: strStart + off
      let leaf = allocNode(t, eStart, strLen - off, pid)
      # Insert sorted by first char for deterministic DFS rank ordering
      var p: int32 = -1
      var q = t.firstChild[cur]
      while q >= 0 and t.text[t.nodes[q].edgeStart] < ch:
        p = q
        q = t.nextSib[q]
      t.nextSib[leaf] = q
      if p < 0:
        t.firstChild[cur] = leaf
      else:
        t.nextSib[p] = leaf
      return

    # Walk along edge of `child`
    let eStart = t.nodes[child].edgeStart
    let eLen = t.nodes[child].edgeLen
    let stepDir = if t.isRev: -1'i32 else: 1'i32
    var j: int32 = 1
    while j < eLen and off + j < strLen:
      let ec = t.text[eStart + stepDir * j]
      let sc = if t.isRev: t.text[strStart - (off + j)] else: t.text[strStart + off + j]
      if ec != sc:
        break
      inc j

    if j == eLen:
      cur = child
      off += eLen
    else:
      # Split `child` at `j`!
      let splitNode = allocNode(t, eStart, j, -1)
      # Replace `child` with `splitNode` in `cur`'s child list
      if prevCh < 0:
        t.firstChild[cur] = splitNode
      else:
        t.nextSib[prevCh] = splitNode
      t.nextSib[splitNode] = t.nextSib[child]

      # Adjust `child` edge
      t.nodes[child].edgeStart = eStart + stepDir * j
      t.nodes[child].edgeLen = eLen - j
      t.nextSib[child] = -1

      let newStart = if t.isRev: strStart - (off + j) else: strStart + off + j
      let newLeaf = allocNode(t, newStart, strLen - (off + j), pid)

      let cOld = t.text[t.nodes[child].edgeStart]
      let cNew = t.text[t.nodes[newLeaf].edgeStart]
      if cOld <= cNew:
        t.firstChild[splitNode] = child
        t.nextSib[child] = newLeaf
        t.nextSib[newLeaf] = -1
      else:
        t.firstChild[splitNode] = newLeaf
        t.nextSib[newLeaf] = child
        t.nextSib[child] = -1
      return

  # Exact prefix match at internal node `cur` (e.g., if a phrase ends at same string)
  # Add a tiny sentinel leaf if cur already has children or pid >= 0
  if t.nodes[cur].phraseId < 0 and t.firstChild[cur] < 0:
    t.nodes[cur].phraseId = pid
  else:
    let dummy = allocNode(t, 0, 0, pid)
    t.nextSib[dummy] = t.firstChild[cur]
    t.firstChild[cur] = dummy

proc assignDfsRanks(t: var PhraseTrie, u: int32) =
  t.nodes[u].dfsL = t.curRank
  if t.nodes[u].phraseId >= 0:
    let pid = t.nodes[u].phraseId
    t.leafRanks[pid] = t.curRank
    t.rankToPhrase[t.curRank] = pid
    inc t.curRank
  var c = t.firstChild[u]
  while c >= 0:
    assignDfsRanks(t, c)
    c = t.nextSib[c]
  t.nodes[u].dfsR = t.curRank

proc buildPhraseTries*(parse: LzParse): (PhraseTrie, PhraseTrie) =
  let z = parse.numPhrases
  let maxNodes = z * 3 + 16

  var revT: PhraseTrie
  revT.isRev = true
  revT.text = parse.text
  revT.textLen = parse.textLen
  revT.nodeCap = maxNodes
  revT.nodes = cast[ptr UncheckedArray[TrieNode]](glorp_malloc(csize_t(maxNodes) * csize_t(sizeof(TrieNode))))
  revT.firstChild = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(maxNodes) * 4))
  revT.nextSib = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(maxNodes) * 4))
  revT.leafRanks = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  revT.rankToPhrase = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  revT.nodeCount = 0
  revT.curRank = 0
  discard allocNode(revT, 0, 0, -1)

  var suffT: PhraseTrie
  suffT.isRev = false
  suffT.text = parse.text
  suffT.textLen = parse.textLen
  suffT.nodeCap = maxNodes
  suffT.nodes = cast[ptr UncheckedArray[TrieNode]](glorp_malloc(csize_t(maxNodes) * csize_t(sizeof(TrieNode))))
  suffT.firstChild = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(maxNodes) * 4))
  suffT.nextSib = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(maxNodes) * 4))
  suffT.leafRanks = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  suffT.rankToPhrase = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  suffT.nodeCount = 0
  suffT.curRank = 0
  discard allocNode(suffT, 0, 0, -1)

  for i in 0 ..< z:
    let ph = parse.phrases[i]
    let revLen = ph.endPos - ph.startPos + 1
    insertString(revT, ph.endPos, revLen, i)

    let suffStart = ph.endPos + 1
    let suffLen = parse.textLen - suffStart
    insertString(suffT, suffStart, suffLen, i)

  assignDfsRanks(revT, 0)
  assignDfsRanks(suffT, 0)
  (revT, suffT)

# Matches `pat[pStart ..< pEnd]` (or reversed if `t.isRev`) and returns DFS leaf interval `[l, r)`
proc matchTrieInterval*(t: PhraseTrie, pat: ptr UncheckedArray[uint8], pLen: int32): (int32, int32) =
  if pLen == 0:
    return (t.nodes[0].dfsL, t.nodes[0].dfsR)
  var cur: int32 = 0
  var off: int32 = 0
  let stepDir = if t.isRev: -1'i32 else: 1'i32
  while off < pLen:
    let ch = if t.isRev: pat[pLen - 1 - off] else: pat[off]
    var child = t.firstChild[cur]
    while child >= 0:
      if t.nodes[child].edgeLen > 0 and t.text[t.nodes[child].edgeStart] == ch:
        break
      child = t.nextSib[child]
    if child < 0:
      return (0, 0)
    let eStart = t.nodes[child].edgeStart
    let eLen = t.nodes[child].edgeLen
    var j: int32 = 1
    while j < eLen and off + j < pLen:
      let ec = t.text[eStart + stepDir * j]
      let pc = if t.isRev: pat[pLen - 1 - (off + j)] else: pat[off + j]
      if ec != pc:
        return (0, 0)
      inc j
    if off + j == pLen:
      return (t.nodes[child].dfsL, t.nodes[child].dfsR)
    cur = child
    off += eLen
  (t.nodes[cur].dfsL, t.nodes[cur].dfsR)
