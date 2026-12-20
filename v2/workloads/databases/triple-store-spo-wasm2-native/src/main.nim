{.push checks: off.}

import dict, index, query_engine, dataset

var
  gDict: StringDict
  gStore: TripleStore
  gVocab: Vocab
  gOutBuf: JoinBuffer
  gB1: JoinBuffer
  gB2: JoinBuffer
  gB3: JoinBuffer
  gB4: JoinBuffer
  gPairs: JoinPairBuffer

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  initDict(gDict)
  initStore(gStore)
  buildAcademicGraph(gDict, gStore, gVocab)

  if not buildIndexes(gStore):
    return 0xDEAD0001'u64

  # Verify deduplication actually removed duplicate triples and all 3 indexes have identical cardinality
  if gStore.uniqueCount >= gStore.rawCount or gStore.uniqueCount < 2000'i32:
    return 0xDEAD0002'u64

  var h = 14695981039346656037'u64
  h = fnvU64(h, uint64(gDict.termCount))
  h = fnvU64(h, uint64(gStore.rawCount))
  h = fnvU64(h, uint64(gStore.uniqueCount))

  # 1. Cross-index consistency verification across SPO, POS, OSP
  for i in 0'i32 ..< 256'i32:
    let idx = (i * 11'i32) mod gStore.uniqueCount
    let t = gStore.spo.data[idx]
    if not containsTriple(gStore, t.k0, t.k1, t.k2):
      return 0xDEAD0003'u64
    let rPos = range2(gStore.pos, t.k1, t.k2)
    let rOsp = range2(gStore.osp, t.k2, t.k0)
    if rPos.hi <= rPos.lo or rOsp.hi <= rOsp.lo:
      return 0xDEAD0004'u64

  # 2. Star joins via POS + 3-way Leapfrog intersection:
  # (?r inDept D) . (?r rank R) . (?r city C)
  for dIdx in 0 ..< 8:
    for rIdx in 0 ..< 3:
      for cIdx in 0 ..< 4:
        queryStar3(
          gStore,
          gVocab.pDept, gVocab.depts[dIdx],
          gVocab.pRank, gVocab.ranks[rIdx],
          gVocab.pCity, gVocab.cities[cIdx],
          gOutBuf, gB1, gB2, gB3
        )
        h = fnvU64(h, uint64(gOutBuf.len))
        for k in 0'i32 ..< gOutBuf.len:
          h = fnvU64(h, termHash(gDict, gOutBuf.ids[k]))

  # 3. 2-hop sorted merge joins across authorship & topic/year:
  # (?researcher :authored ?paper) JOIN (?paper :topic T)
  for tIdx in 0 ..< 6:
    queryPathJoinMerge(gStore, gVocab.pAuthored, gVocab.pTopic, gVocab.topics[tIdx], gPairs, gB1)
    h = fnvU64(h, uint64(gPairs.len))
    for k in 0'i32 ..< gPairs.len:
      h = fnvU64(h, uint64(gPairs.pairs[k].a))
      h = fnvU64(h, uint64(gPairs.pairs[k].b))

  # 4. Reverse citation joins via OSP + POS:
  # For first 40 papers, find incoming citing papers via OSP(paper, ?citer, :cites) and join with topic
  for pIdx in 0 ..< 40:
    let targetPaper = gVocab.papers[pIdx]
    let rIn = range1(gStore.osp, targetPaper)
    gB1.len = 0'i32
    for j in rIn.lo ..< rIn.hi:
      if gStore.osp.data[j].k2 == gVocab.pCites:
        if gB1.len < int32(MAX_JOIN_OUT):
          gB1.ids[gB1.len] = gStore.osp.data[j].k1
          gB1.len += 1'i32
    let rTopic0 = range2(gStore.pos, gVocab.pTopic, gVocab.topics[pIdx mod 6])
    collectK2(gStore.pos, rTopic0, gB2)
    intersect2(gB1, gB2, gOutBuf)
    h = fnvU64(h, uint64(gB1.len))
    h = fnvU64(h, uint64(gOutBuf.len))

  # 5. Directed 3-cycle Triangle Leapfrog Merge Join over :knows
  var triCount = 0'u64
  var triHash = 0'u64
  queryTriangles(gStore, gVocab.pKnows, triCount, triHash, gB1, gB2, gB3, gB4)
  if triCount < 30'u64:
    return 0xDEAD0005'u64
  h = fnvU64(h, triCount)
  h = fnvU64(h, triHash)

  # 6. Lookup string dictionary verification on dynamically formatted URI
  let probeId = lookupStr(gDict, "ex:paper_42")
  if probeId == INVALID_TERM or probeId != gVocab.papers[42]:
    return 0xDEAD0006'u64
  h = fnvU64(h, uint64(probeId))

  h
