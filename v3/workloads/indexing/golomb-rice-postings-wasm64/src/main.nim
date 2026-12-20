{.push checks: off.}

import bitstream, codec, gallop

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

const
  NUM_LISTS = 24

var
  g_streamBuf: BitStreamBuf
  g_metas: array[NUM_LISTS, EncodedList]
  g_rawLists: array[NUM_LISTS, array[MAX_LIST_LEN, uint32]]
  g_rawLens: array[NUM_LISTS, int]
  g_decoded: array[MAX_LIST_LEN, uint32]
  g_outGallop: array[MAX_LIST_LEN, uint32]
  g_outRef: array[MAX_LIST_LEN, uint32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for b in 0 ..< 8:
    h = (h xor ((v shr uint64(b * 8)) and 0xFF'u64)) * 1099511628211'u64
  h

proc buildCorpus() =
  var rng = 0x474F4C4F4D425249'u64
  # Common backbone docIDs shared across lists so intersections are rich & non-trivial
  for listIdx in 0 ..< NUM_LISTS:
    let mode = listIdx mod 4
    let n = case mode
      of 0: 1200
      of 1: 640
      of 2: 320
      else: 160
    g_rawLens[listIdx] = n
    var doc = uint32((splitmix64(rng) and 7'u64) + 1'u32)
    for i in 0 ..< n:
      g_rawLists[listIdx][i] = doc
      let r = splitmix64(rng)
      var step: uint32
      if mode == 0:
        # Dense clustered postings (small M)
        step = if (r and 15'u64) == 0'u64: uint32((r shr 4) and 63'u64) + 1'u32
               else: uint32((r shr 4) and 3'u64) + 1'u32
      elif mode == 1:
        # Medium gaps
        step = uint32((r and 31'u64) + 1'u32)
      elif mode == 2:
        # Bursty bimodal gaps
        step = if (r and 7'u64) == 0'u64: uint32((r shr 3) and 255'u64) + 1'u32
               else: uint32((r shr 3) and 7'u64) + 1'u32
      else:
        # Sparse postings (large M)
        step = uint32((r and 255'u64) + 16'u32)
      # Inject deterministic shared milestones so multi-way intersections hit
      if (i mod 5) == 0:
        let nextAnchor = ((doc div 256'u32) + 1'u32) * 256'u32
        if nextAnchor > doc and (nextAnchor - doc) <= 256'u32:
          doc = nextAnchor
        else:
          doc += step
      else:
        doc += step

proc referenceIntersect2(a: openArray[uint32], na: int, b: openArray[uint32], nb: int,
                         outDocs: var openArray[uint32]): int =
  var i = 0
  var j = 0
  var k = 0
  while i < na and j < nb:
    if a[i] == b[j]:
      outDocs[k] = a[i]
      inc k
      inc i
      inc j
    elif a[i] < b[j]:
      inc i
    else:
      inc j
  k

proc referenceIntersectN(idxs: openArray[int], outDocs: var openArray[uint32]): int =
  var tmpA: array[MAX_LIST_LEN, uint32]
  var tmpB: array[MAX_LIST_LEN, uint32]
  let n0 = g_rawLens[idxs[0]]
  for i in 0 ..< n0:
    tmpA[i] = g_rawLists[idxs[0]][i]
  var curLen = n0
  for m in 1 ..< idxs.len:
    let idx = idxs[m]
    curLen = referenceIntersect2(tmpA, curLen, g_rawLists[idx], g_rawLens[idx], tmpB)
    for i in 0 ..< curLen:
      tmpA[i] = tmpB[i]
  for i in 0 ..< curLen:
    outDocs[i] = tmpA[i]
  curLen

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  buildCorpus()

  var h = 14695981039346656037'u64
  var nextByte = 0

  # 1. Encode all lists and verify bit-exact round-trip decode
  for i in 0 ..< NUM_LISTS:
    nextByte = encodePostingList(g_rawLists[i], g_rawLens[i], addr g_streamBuf, nextByte, g_metas[i])
    let decLen = decodeAll(g_metas[i], addr g_streamBuf, g_decoded)
    if decLen != g_rawLens[i]:
      return 0'u64
    for j in 0 ..< decLen:
      if g_decoded[j] != g_rawLists[i][j]:
        return 0'u64
    h = fnv1aU64(h, uint64(g_metas[i].k))
    h = fnv1aU64(h, uint64(g_metas[i].totalBits))
    h = fnv1aU64(h, uint64(g_metas[i].anchorCount))

  h = fnv1aU64(h, uint64(nextByte))

  # 2. Pairwise intersections (20 queries)
  for q in 0 ..< 20:
    let a = q mod NUM_LISTS
    let b = (q * 5 + 3) mod NUM_LISTS
    if a == b:
      continue
    var metas2 = [addr g_metas[a], addr g_metas[b]]
    let got = intersectGallop(metas2, addr g_streamBuf, g_outGallop, MAX_LIST_LEN)
    var idxs2 = [a, b]
    let exp = referenceIntersectN(idxs2, g_outRef)
    if got != exp:
      return 0'u64
    h = fnv1aU64(h, uint64(got))
    for i in 0 ..< got:
      if g_outGallop[i] != g_outRef[i]:
        return 0'u64
      h = fnv1aU64(h, uint64(g_outGallop[i]))

  # 3. Three-way intersections (12 queries)
  for q in 0 ..< 12:
    let a = (q * 2) mod NUM_LISTS
    let b = (q * 2 + 5) mod NUM_LISTS
    let c = (q * 3 + 11) mod NUM_LISTS
    var metas3 = [addr g_metas[a], addr g_metas[b], addr g_metas[c]]
    let got = intersectGallop(metas3, addr g_streamBuf, g_outGallop, MAX_LIST_LEN)
    var idxs3 = [a, b, c]
    let exp = referenceIntersectN(idxs3, g_outRef)
    if got != exp:
      return 0'u64
    h = fnv1aU64(h, uint64(got))
    for i in 0 ..< got:
      if g_outGallop[i] != g_outRef[i]:
        return 0'u64
      h = fnv1aU64(h, uint64(g_outGallop[i]))

  # 4. Four-way intersections (6 queries)
  for q in 0 ..< 6:
    let a = q
    let b = (q + 4) mod NUM_LISTS
    let c = (q + 8) mod NUM_LISTS
    let d = (q + 12) mod NUM_LISTS
    var metas4 = [addr g_metas[a], addr g_metas[b], addr g_metas[c], addr g_metas[d]]
    let got = intersectGallop(metas4, addr g_streamBuf, g_outGallop, MAX_LIST_LEN)
    var idxs4 = [a, b, c, d]
    let exp = referenceIntersectN(idxs4, g_outRef)
    if got != exp:
      return 0'u64
    h = fnv1aU64(h, uint64(got))
    for i in 0 ..< got:
      if g_outGallop[i] != g_outRef[i]:
        return 0'u64
      h = fnv1aU64(h, uint64(g_outGallop[i]))

  h
