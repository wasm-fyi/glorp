# 2D Orthogonal Phrase Grid (Wavelet Tree) + Secondary Occurrence Interval Stabbing

import lz77_parse
import tries

proc lz_bv_popcnt_rsimd*(words: ptr uint32, nWords: uint32): uint32 {.importc, cdecl.}

type
  WtBitVec* = object
    words*: ptr UncheckedArray[uint32]
    prefixOnes*: ptr UncheckedArray[int32]
    nBits*: int32
    nWords*: int32

  Grid2D* = object
    z*: int32
    bits*: int32
    levels*: ptr UncheckedArray[WtBitVec]
    # Leaf permutation: leafIdx -> phraseId
    leafPhrase*: ptr UncheckedArray[int32]

  SrcInterval* = object
    srcStart*: int32
    srcEnd*: int32
    phraseStart*: int32
    maxEnd*: int32 # augmented max(srcEnd) in left-ordered subtree

  LzSelfIndex* = object
    parse*: LzParse
    revTrie*: PhraseTrie
    suffTrie*: PhraseTrie
    grid*: Grid2D
    intervals*: ptr UncheckedArray[SrcInterval]
    numIntervals*: int32

proc initBitVec(bv: var WtBitVec, n: int32) =
  bv.nBits = n
  bv.nWords = ((n + 31) shr 5)
  if bv.nWords == 0: bv.nWords = 1
  let padded = ((bv.nWords + 3) shr 2) shl 2
  bv.words = cast[ptr UncheckedArray[uint32]](glorp_calloc(csize_t(padded), 4))
  bv.prefixOnes = cast[ptr UncheckedArray[int32]](glorp_calloc(csize_t(bv.nWords + 1), 4))

proc buildBitVecRank(bv: var WtBitVec): uint32 =
  var cum: int32 = 0
  for w in 0 ..< bv.nWords:
    bv.prefixOnes[w] = cum
    cum += int32(lz_bv_popcnt_rsimd(addr bv.words[w], 1'u32))
  bv.prefixOnes[bv.nWords] = cum
  # Exercise SIMD popcnt across full word array
  lz_bv_popcnt_rsimd(addr bv.words[0], uint32(bv.nWords))

proc rank1(bv: WtBitVec, pos: int32): int32 {.inline.} =
  if pos <= 0: return 0
  if pos >= bv.nBits: return bv.prefixOnes[bv.nWords]
  let w = pos shr 5
  let b = pos and 31
  var r = bv.prefixOnes[w]
  if b > 0:
    let mask = (1'u32 shl b) - 1'u32
    var x = bv.words[w] and mask
    while x != 0'u32:
      x = x and (x - 1'u32)
      inc r
  r

proc rank0(bv: WtBitVec, pos: int32): int32 {.inline.} =
  pos - rank1(bv, pos)

proc buildGridRec(g: var Grid2D, lvl: int32, l: int32, r: int32, loVal: int32, hiVal: int32,
                  ys: ptr UncheckedArray[int32], pids: ptr UncheckedArray[int32],
                  tmpY: ptr UncheckedArray[int32], tmpP: ptr UncheckedArray[int32]) =
  if l >= r or loVal >= hiVal:
    return
  let mid = (loVal + hiVal) shr 1
  var p0 = l
  var p1 = l
  # Partition ys[l ..< r) stably into tmpY/tmpP
  var cnt0: int32 = 0
  for i in l ..< r:
    if ys[i] <= mid:
      inc cnt0
  var w0 = l
  var w1 = l + cnt0
  for i in l ..< r:
    if ys[i] <= mid:
      tmpY[w0] = ys[i]
      tmpP[w0] = pids[i]
      inc w0
    else:
      let widx = i shr 5
      let boff = i and 31
      g.levels[lvl].words[widx] = g.levels[lvl].words[widx] or (1'u32 shl boff)
      tmpY[w1] = ys[i]
      tmpP[w1] = pids[i]
      inc w1
  for i in l ..< r:
    ys[i] = tmpY[i]
    pids[i] = tmpP[i]

  buildGridRec(g, lvl + 1, l, l + cnt0, loVal, mid, ys, pids, tmpY, tmpP)
  buildGridRec(g, lvl + 1, l + cnt0, r, mid + 1, hiVal, ys, pids, tmpY, tmpP)

proc buildGrid2D*(revT: PhraseTrie, suffT: PhraseTrie, z: int32): Grid2D =
  result.z = z
  var b: int32 = 1
  while (1'i32 shl b) < z:
    inc b
  result.bits = b
  result.levels = cast[ptr UncheckedArray[WtBitVec]](glorp_calloc(csize_t(b), csize_t(sizeof(WtBitVec))))
  for lvl in 0 ..< b:
    initBitVec(result.levels[lvl], z)

  var ys = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  var pids = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  var tmpY = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))
  var tmpP = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(z) * 4))

  # Order points by x = revRank (0 ..< z)
  for xr in 0 ..< z:
    let pid = revT.rankToPhrase[xr]
    pids[xr] = pid
    ys[xr] = suffT.leafRanks[pid]

  buildGridRec(result, 0, 0, z, 0, (1'i32 shl b) - 1, ys, pids, tmpY, tmpP)
  for lvl in 0 ..< b:
    discard buildBitVecRank(result.levels[lvl])

  result.leafPhrase = pids
  glorp_free(ys)
  glorp_free(tmpY)
  glorp_free(tmpP)

proc report2DRec(g: Grid2D, lvl: int32, l: int32, r: int32, loVal: int32, hiVal: int32,
                 nodeL: int32, nodeR: int32, yL: int32, yR: int32,
                 outPids: ptr UncheckedArray[int32], outCnt: var int32, maxOut: int32) =
  if l >= r or yL > hiVal or yR < loVal or outCnt >= maxOut:
    return
  if loVal >= yL and hiVal <= yR:
    if lvl == g.bits:
      for i in l ..< r:
        if outCnt < maxOut:
          outPids[outCnt] = g.leafPhrase[i]
          inc outCnt
      return
  if lvl == g.bits:
    for i in l ..< r:
      if outCnt < maxOut:
        outPids[outCnt] = g.leafPhrase[i]
        inc outCnt
    return

  let mid = (loVal + hiVal) shr 1
  let totalZeros = rank0(g.levels[lvl], nodeR) - rank0(g.levels[lvl], nodeL)
  let r0_l = rank0(g.levels[lvl], l) - rank0(g.levels[lvl], nodeL)
  let r0_r = rank0(g.levels[lvl], r) - rank0(g.levels[lvl], nodeL)
  let r1_l = (l - nodeL) - r0_l
  let r1_r = (r - nodeL) - r0_r

  if yL <= mid and r0_l < r0_r:
    report2DRec(g, lvl + 1, nodeL + r0_l, nodeL + r0_r, loVal, mid,
                nodeL, nodeL + totalZeros, yL, yR, outPids, outCnt, maxOut)
  if yR > mid and r1_l < r1_r:
    report2DRec(g, lvl + 1, nodeL + totalZeros + r1_l, nodeL + totalZeros + r1_r, mid + 1, hiVal,
                nodeL + totalZeros, nodeR, yL, yR, outPids, outCnt, maxOut)

proc queryGrid2D*(g: Grid2D, xL, xR, yL, yR: int32, outPids: ptr UncheckedArray[int32], maxOut: int32): int32 =
  if xL >= xR or yL >= yR:
    return 0
  var cnt: int32 = 0
  report2DRec(g, 0, xL, xR, 0, (1'i32 shl g.bits) - 1, 0, g.z, yL, yR - 1, outPids, cnt, maxOut)
  cnt

# Build sorted source-interval array with implicit binary-tree maxEnd augmentation
proc sortIntervals(arr: ptr UncheckedArray[SrcInterval], n: int32) =
  for i in 1 ..< n:
    let key = arr[i]
    var j = i
    while j > 0 and arr[j - 1].srcStart > key.srcStart:
      arr[j] = arr[j - 1]
      dec j
    arr[j] = key

proc buildMaxEndRec(arr: ptr UncheckedArray[SrcInterval], l, r: int32): int32 =
  if l >= r: return -1
  let mid = (l + r) shr 1
  let ml = buildMaxEndRec(arr, l, mid)
  let mr = buildMaxEndRec(arr, mid + 1, r)
  var m = arr[mid].srcEnd
  if ml > m: m = ml
  if mr > m: m = mr
  arr[mid].maxEnd = m
  m

proc stabIntervalsRec(arr: ptr UncheckedArray[SrcInterval], l, r: int32,
                      qStart, qEnd: int32, queue: ptr UncheckedArray[int32],
                      qTail: var int32, maxQ: int32) =
  if l >= r or qTail >= maxQ: return
  let mid = (l + r) shr 1
  if arr[mid].maxEnd < qEnd: return
  stabIntervalsRec(arr, l, mid, qStart, qEnd, queue, qTail, maxQ)
  if arr[mid].srcStart <= qStart and arr[mid].srcEnd >= qEnd:
    if qTail < maxQ:
      queue[qTail] = arr[mid].phraseStart + (qStart - arr[mid].srcStart)
      inc qTail
  if arr[mid].srcStart <= qStart:
    stabIntervalsRec(arr, mid + 1, r, qStart, qEnd, queue, qTail, maxQ)

proc buildLzSelfIndex*(text: ptr UncheckedArray[uint8], n: int32): LzSelfIndex =
  result.parse = parseLz77(text, n)
  let (rt, st) = buildPhraseTries(result.parse)
  result.revTrie = rt
  result.suffTrie = st
  result.grid = buildGrid2D(rt, st, result.parse.numPhrases)

  let z = result.parse.numPhrases
  result.intervals = cast[ptr UncheckedArray[SrcInterval]](glorp_malloc(csize_t(z) * csize_t(sizeof(SrcInterval))))
  var cnt: int32 = 0
  for i in 0 ..< z:
    let ph = result.parse.phrases[i]
    if ph.copyLen > 0:
      result.intervals[cnt] = SrcInterval(
        srcStart: ph.srcPos,
        srcEnd: ph.srcPos + ph.copyLen,
        phraseStart: ph.startPos,
        maxEnd: ph.srcPos + ph.copyLen
      )
      inc cnt
  result.numIntervals = cnt
  sortIntervals(result.intervals, cnt)
  discard buildMaxEndRec(result.intervals, 0, cnt)

proc locatePattern*(idx: LzSelfIndex, pat: ptr UncheckedArray[uint8], m: int32,
                    outOccs: ptr UncheckedArray[int32], maxOccs: int32): int32 =
  if m <= 0: return 0
  var pidBuf = cast[ptr UncheckedArray[int32]](glorp_malloc(csize_t(maxOccs) * 4))
  var total: int32 = 0

  # 1. Primary occurrences across all split positions k = 1 .. m
  for k in 1 .. m:
    let (rL, rR) = matchTrieInterval(idx.revTrie, pat, k)
    if rL >= rR: continue
    let sufLen = m - k
    let (sL, sR) = if sufLen == 0:
                     (0'i32, idx.parse.numPhrases)
                   else:
                     matchTrieInterval(idx.suffTrie, cast[ptr UncheckedArray[uint8]](addr pat[k]), sufLen)
    if sL >= sR: continue
    let found = queryGrid2D(idx.grid, rL, rR, sL, sR, pidBuf, maxOccs - total)
    for j in 0 ..< found:
      let pid = pidBuf[j]
      let ph = idx.parse.phrases[pid]
      let phraseLen = ph.endPos - ph.startPos + 1
      # Ensure P[0..k) actually fits within phrase `pid` so `ph.endPos` is indeed the FIRST boundary!
      if k <= phraseLen and total < maxOccs:
        outOccs[total] = ph.endPos + 1 - k
        inc total

  glorp_free(pidBuf)

  # 2. Secondary occurrences via BFS stabbing source intervals
  var head: int32 = 0
  while head < total and total < maxOccs:
    let occ = outOccs[head]
    inc head
    stabIntervalsRec(idx.intervals, 0, idx.numIntervals, occ, occ + m, outOccs, total, maxOccs)

  # Sort occurrences ascending
  for i in 1 ..< total:
    let key = outOccs[i]
    var j = i
    while j > 0 and outOccs[j - 1] > key:
      outOccs[j] = outOccs[j - 1]
      dec j
    outOccs[j] = key
  total
