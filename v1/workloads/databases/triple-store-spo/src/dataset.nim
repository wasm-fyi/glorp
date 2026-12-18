{.push checks: off.}

import dict, index

type
  Vocab* = object
    rdfType*: uint32
    tResearcher*: uint32
    tPaper*: uint32
    tDept*: uint32
    pDept*: uint32
    pRank*: uint32
    pCity*: uint32
    pAuthored*: uint32
    pCites*: uint32
    pTopic*: uint32
    pKnows*: uint32
    pYear*: uint32

    depts*: array[8, uint32]
    ranks*: array[3, uint32]
    cities*: array[4, uint32]
    topics*: array[6, uint32]
    years*: array[5, uint32]
    researchers*: array[120, uint32]
    papers*: array[240, uint32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc buildAcademicGraph*(d: var StringDict, ts: var TripleStore, v: var Vocab) =
  v.rdfType = internStr(d, "rdf:type")
  v.tResearcher = internStr(d, "ex:Researcher")
  v.tPaper = internStr(d, "ex:Paper")
  v.tDept = internStr(d, "ex:Department")
  v.pDept = internStr(d, "ex:inDept")
  v.pRank = internStr(d, "ex:rank")
  v.pCity = internStr(d, "ex:city")
  v.pAuthored = internStr(d, "ex:authored")
  v.pCites = internStr(d, "ex:cites")
  v.pTopic = internStr(d, "ex:topic")
  v.pKnows = internStr(d, "ex:knows")
  v.pYear = internStr(d, "ex:pubYear")

  for i in 0 ..< 8:
    v.depts[i] = internFormatted(d, "ex:dept_", uint32(i))
    addTriple(ts, v.depts[i], v.rdfType, v.tDept)
  v.ranks[0] = internStr(d, "ex:Assistant")
  v.ranks[1] = internStr(d, "ex:Associate")
  v.ranks[2] = internStr(d, "ex:FullProf")
  v.cities[0] = internStr(d, "ex:Zurich")
  v.cities[1] = internStr(d, "ex:Boston")
  v.cities[2] = internStr(d, "ex:Tokyo")
  v.cities[3] = internStr(d, "ex:Toronto")
  for i in 0 ..< 6:
    v.topics[i] = internFormatted(d, "ex:topic_", uint32(i))
  for i in 0 ..< 5:
    v.years[i] = internFormatted(d, "lit:year_", uint32(2020 + i))

  var rng = 0x5350_4F5F_504F_5331'u64

  for i in 0 ..< 120:
    let rId = internFormatted(d, "ex:res_", uint32(i))
    v.researchers[i] = rId
    addTriple(ts, rId, v.rdfType, v.tResearcher)
    addTriple(ts, rId, v.pDept, v.depts[i mod 8])
    addTriple(ts, rId, v.pRank, v.ranks[i mod 3])
    addTriple(ts, rId, v.pCity, v.cities[(i div 8) mod 4])
    # Intentional duplicate triple to test deduplication
    if (i and 7) == 0:
      addTriple(ts, rId, v.pDept, v.depts[i mod 8])

  for p in 0 ..< 240:
    let pId = internFormatted(d, "ex:paper_", uint32(p))
    v.papers[p] = pId
    addTriple(ts, pId, v.rdfType, v.tPaper)
    addTriple(ts, pId, v.pTopic, v.topics[p mod 6])
    addTriple(ts, pId, v.pYear, v.years[p mod 5])

    # 2 authors per paper
    let a1 = (p * 7 + int(splitmix64(rng) mod 5'u64)) mod 120
    let a2 = (a1 + 1 + int(splitmix64(rng) mod 11'u64)) mod 120
    addTriple(ts, v.researchers[a1], v.pAuthored, pId)
    addTriple(ts, v.researchers[a2], v.pAuthored, pId)

    # Citations to earlier papers + occasional cross-topic citations
    if p >= 3:
      let c1 = p - 1 - int(splitmix64(rng) mod 3'u64)
      let c2 = int(splitmix64(rng) mod uint64(p))
      addTriple(ts, pId, v.pCites, v.papers[c1])
      if c2 != c1:
        addTriple(ts, pId, v.pCites, v.papers[c2])

  # Social collaboration graph with triangles & 3-hop paths
  for i in 0 ..< 120:
    let n1 = (i + 1) mod 120
    let n2 = (i + 2) mod 120
    let n3 = (i + 3) mod 120
    addTriple(ts, v.researchers[i], v.pKnows, v.researchers[n1])
    addTriple(ts, v.researchers[i], v.pKnows, v.researchers[n2])
    if (i mod 3) == 0:
      # Plant directed 3-cycle i -> i+1 -> i+2 -> i
      addTriple(ts, v.researchers[n2], v.pKnows, v.researchers[i])
    let rJump = int(splitmix64(rng) mod 120'u64)
    if rJump != i:
      addTriple(ts, v.researchers[i], v.pKnows, v.researchers[rJump])
    if (i and 1) == 0:
      addTriple(ts, v.researchers[i], v.pKnows, v.researchers[n3])
