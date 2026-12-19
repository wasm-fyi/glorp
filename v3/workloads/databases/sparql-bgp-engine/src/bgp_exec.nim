# SPARQL Basic Graph Pattern (BGP) Join, FILTER, and OPTIONAL Left-Outer Join Engine
import dict, triple_index

proc sparql_filter_range_4*(vals4: ptr int32, lo: int32, hi: int32): uint32 {.importc, cdecl.}

type
  PredVocab* = object
    rdfType*: uint64
    pAuthor*: uint64
    pAffil*: uint64
    pYear*: uint64
    pScore*: uint64
    pVenue*: uint64
    pCites*: uint64
    pAward*: uint64
    pHomepage*: uint64
    clsPaper*: uint64
    clsAuthor*: uint64

  QueryStats* = object
    q1Rows*: uint32
    q2Rows*: uint32
    q2OptMatched*: uint32
    q3Rows*: uint32
    q4Rows*: uint32
    q5CrossCheckRows*: uint32
    digest*: uint64

proc mix64(h, x: uint64): uint64 {.inline.} =
  var z = h xor x
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc populateRdfKnowledgeGraph*(v: var PredVocab) =
  v.rdfType = internStatic("rdf:type", uint8(TAG_IRI))
  v.pAuthor = internStatic("ex:hasAuthor", uint8(TAG_IRI))
  v.pAffil = internStatic("ex:affiliatedWith", uint8(TAG_IRI))
  v.pYear = internStatic("ex:year", uint8(TAG_IRI))
  v.pScore = internStatic("ex:score", uint8(TAG_IRI))
  v.pVenue = internStatic("ex:venue", uint8(TAG_IRI))
  v.pCites = internStatic("ex:cites", uint8(TAG_IRI))
  v.pAward = internStatic("ex:award", uint8(TAG_IRI))
  v.pHomepage = internStatic("ex:homepage", uint8(TAG_IRI))
  v.clsPaper = internStatic("ex:Paper", uint8(TAG_IRI))
  v.clsAuthor = internStatic("ex:Author", uint8(TAG_IRI))

  var orgs: array[8, uint64]
  for i in 0 ..< 8:
    orgs[i] = internPrefixed("ex:org/", uint32(i), uint8(TAG_IRI))

  var venues: array[6, uint64]
  for i in 0 ..< 6:
    venues[i] = internPrefixed("ex:venue/", uint32(i), uint8(TAG_IRI))

  var awards: array[3, uint64]
  for i in 0 ..< 3:
    awards[i] = internPrefixed("ex:award/", uint32(i), uint8(TAG_IRI))

  # 120 authors with affiliations & sparse homepages
  var authors: array[120, uint64]
  for a in 0 ..< 120:
    authors[a] = internPrefixed("ex:author/", uint32(a), uint8(TAG_IRI))
    addTriple(authors[a], v.rdfType, v.clsAuthor)
    addTriple(authors[a], v.pAffil, orgs[(a * 3 + 1) mod 8])
    if (a mod 3) == 0:
      let hp = internPrefixed("https://dblp.example/a/", uint32(a), uint8(TAG_STR))
      addTriple(authors[a], v.pHomepage, hp)

  # 420 papers with 2 authors, year, score, venue, citations, and sparse awards
  var papers: array[420, uint64]
  for p in 0 ..< 420:
    papers[p] = internPrefixed("ex:paper/", uint32(p), uint8(TAG_IRI))
    addTriple(papers[p], v.rdfType, v.clsPaper)
    let a1 = (p * 5 + 3) mod 120
    let a2 = (p * 7 + 11) mod 120
    addTriple(papers[p], v.pAuthor, authors[a1])
    if a2 != a1:
      addTriple(papers[p], v.pAuthor, authors[a2])
    let yr = int32(2016 + (p mod 10))
    let sc = int32(450 + ((p * 37) mod 550))
    addTriple(papers[p], v.pYear, internInt(yr))
    addTriple(papers[p], v.pScore, internInt(sc))
    addTriple(papers[p], v.pVenue, venues[p mod 6])
    if p >= 24 and (p mod 2) == 0:
      addTriple(papers[p], v.pCites, papers[(p - 17) mod p])
      if (p mod 4) == 0:
        addTriple(papers[p], v.pCites, papers[(p - 9) mod p])
    if (p mod 5) == 0:
      addTriple(papers[p], v.pAward, awards[p mod 3])

# Q1: SELECT ?author ?paper ?yr ?sc WHERE {
#   ?author ex:affiliatedWith ex:org/2 .   (POS index)
#   ?paper  ex:hasAuthor ?author .        (OPS index)
#   ?paper  ex:year ?yr .                 (SPO index)
#   ?paper  ex:score ?sc .                (SPO index)
#   FILTER (?yr >= 2021 && ?yr <= 2025 && ?sc >= 750 && ?sc <= 999)
# }
proc runQuery1(v: PredVocab, stats: var QueryStats) =
  let org2 = internPrefixed("ex:org/", 2'u32, uint8(TAG_IRI))
  let rAuthors = seekRange2(PERM_POS, v.pAffil, org2)

  var yrBatch: array[4, int32]
  var scBatch: array[4, int32]
  var candPaper: array[4, uint64]
  var candAuthor: array[4, uint64]
  var bLen = 0'i32

  template flushBatch() =
    if bLen > 0'i32:
      for k in bLen ..< 4'i32:
        yrBatch[k] = 0'i32
        scBatch[k] = 0'i32
      let mYr = sparql_filter_range_4(addr yrBatch[0], 2021'i32, 2025'i32)
      let mSc = sparql_filter_range_4(addr scBatch[0], 750'i32, 999'i32)
      let mask = mYr and mSc
      for k in 0'i32 ..< bLen:
        if ((mask shr uint32(k)) and 1'u32) != 0'u32:
          stats.q1Rows += 1'u32
          stats.digest = mix64(stats.digest, termSignature(candAuthor[k]))
          stats.digest = mix64(stats.digest, termSignature(candPaper[k]))
          stats.digest = mix64(stats.digest, uint64(yrBatch[k]) * 10000'u64 + uint64(scBatch[k]))
      bLen = 0'i32

  for ai in rAuthors.lo ..< rAuthors.hi:
    let author = gPermIdx[PERM_POS][ai].k2
    let rPapers = seekRange2(PERM_OSP, author, v.pAuthor)
    for pi in rPapers.lo ..< rPapers.hi:
      let paper = gPermIdx[PERM_OSP][pi].k2
      let rYr = seekRange2(PERM_SPO, paper, v.pYear)
      let rSc = seekRange2(PERM_SPO, paper, v.pScore)
      if rYr.lo < rYr.hi and rSc.lo < rSc.hi:
        yrBatch[bLen] = termIntVal(gPermIdx[PERM_SPO][rYr.lo].k2)
        scBatch[bLen] = termIntVal(gPermIdx[PERM_SPO][rSc.lo].k2)
        candPaper[bLen] = paper
        candAuthor[bLen] = author
        bLen += 1'i32
        if bLen == 4'i32:
          flushBatch()
  flushBatch()

# Q2: SELECT ?p2 ?p1 ?venue ?award WHERE {
#   ?p2 ex:cites ?p1 .            (PSO index)
#   ?p1 ex:venue ?venue .         (SPO index)
#   OPTIONAL { ?p2 ex:award ?award . }  (SOP/SPO left-outer join)
# }
proc runQuery2Optional(v: PredVocab, stats: var QueryStats) =
  let rCites = seekRange(PERM_PSO, v.pCites)
  for ci in rCites.lo ..< rCites.hi:
    let p2 = gPermIdx[PERM_PSO][ci].k1
    let p1 = gPermIdx[PERM_PSO][ci].k2
    let rVen = seekRange2(PERM_SPO, p1, v.pVenue)
    for vi in rVen.lo ..< rVen.hi:
      let ven = gPermIdx[PERM_SPO][vi].k2
      let rAw = seekRange2(PERM_SPO, p2, v.pAward)
      if rAw.lo < rAw.hi:
        for awi in rAw.lo ..< rAw.hi:
          let aw = gPermIdx[PERM_SPO][awi].k2
          stats.q2Rows += 1'u32
          stats.q2OptMatched += 1'u32
          stats.digest = mix64(stats.digest, termSignature(p2) xor termSignature(p1))
          stats.digest = mix64(stats.digest, termSignature(ven) xor termSignature(aw))
      else:
        # OPTIONAL left-outer join emits row with UNDEF (0) award
        stats.q2Rows += 1'u32
        stats.digest = mix64(stats.digest, termSignature(p2) xor termSignature(p1))
        stats.digest = mix64(stats.digest, termSignature(ven) xor 0x1111DEAD'u64)

# Q3: 4-way Co-Authorship + OPTIONAL homepage + FILTER (?a1 != ?a2)
# SELECT ?p ?a1 ?a2 ?hp WHERE {
#   ?p ex:venue ex:venue/1 .      (POS index)
#   ?p ex:hasAuthor ?a1 .         (SPO index)
#   ?p ex:hasAuthor ?a2 .         (SPO index)
#   FILTER (?a1 < ?a2)
#   OPTIONAL { ?a2 ex:homepage ?hp }
# }
proc runQuery3CoAuthor(v: PredVocab, stats: var QueryStats) =
  let ven1 = internPrefixed("ex:venue/", 1'u32, uint8(TAG_IRI))
  let rPapers = seekRange2(PERM_POS, v.pVenue, ven1)
  for pi in rPapers.lo ..< rPapers.hi:
    let p = gPermIdx[PERM_POS][pi].k2
    let rAuth = seekRange2(PERM_SPO, p, v.pAuthor)
    for i1 in rAuth.lo ..< rAuth.hi:
      let a1 = gPermIdx[PERM_SPO][i1].k2
      for i2 in rAuth.lo ..< rAuth.hi:
        let a2 = gPermIdx[PERM_SPO][i2].k2
        if a1 >= a2: continue # canonical FILTER (?a1 < ?a2)
        let rHp = seekRange2(PERM_SPO, a2, v.pHomepage)
        let hp = if rHp.lo < rHp.hi: gPermIdx[PERM_SPO][rHp.lo].k2 else: 0'u64
        stats.q3Rows += 1'u32
        stats.digest = mix64(stats.digest, termSignature(p) xor termSignature(a1))
        stats.digest = mix64(stats.digest, termSignature(a2) xor termSignature(hp))

# Q4: Multi-hop citation + venue filter using OPS & SOP permutations
proc runQuery4Chain(v: PredVocab, stats: var QueryStats) =
  let ven3 = internPrefixed("ex:venue/", 3'u32, uint8(TAG_IRI))
  # Papers in venue/3 found via OPS (o = ven3, p = ex:venue)
  let rTarget = seekRange2(PERM_OPS, ven3, v.pVenue)
  for ti in rTarget.lo ..< rTarget.hi:
    let p1 = gPermIdx[PERM_OPS][ti].k2
    # Incoming citations via OPS (o = p1, p = ex:cites)
    let rIn = seekRange2(PERM_OPS, p1, v.pCites)
    for ii in rIn.lo ..< rIn.hi:
      let p2 = gPermIdx[PERM_OPS][ii].k2
      # Authors of citing paper via SOP (s = p2)
      let rAuth = seekRange2(PERM_SPO, p2, v.pAuthor)
      for ai in rAuth.lo ..< rAuth.hi:
        let a = gPermIdx[PERM_SPO][ai].k2
        # Verify affiliation exists via SOP (s = a)
        let rAf = seekRange(PERM_SOP, a)
        stats.q4Rows += uint32(rAf.hi - rAf.lo)
        stats.digest = mix64(stats.digest, termSignature(p2) xor termSignature(a))

# Q5: Cross-check consistency across SPO vs POS vs OPS permutations
proc runQuery5CrossCheck(v: PredVocab, stats: var QueryStats) =
  let rPos = seekRange(PERM_POS, v.pAward)
  let rPso = seekRange(PERM_PSO, v.pAward)
  if (rPos.hi - rPos.lo) != (rPso.hi - rPso.lo):
    while true: discard

  var posSum = 0'u64
  for i in rPos.lo ..< rPos.hi:
    posSum = posSum xor (gPermIdx[PERM_POS][i].k2 * 0x9E3779B97F4A7C15'u64)
  var psoSum = 0'u64
  for i in rPso.lo ..< rPso.hi:
    psoSum = psoSum xor (gPermIdx[PERM_PSO][i].k1 * 0x9E3779B97F4A7C15'u64)

  if posSum != psoSum:
    while true: discard
  stats.q5CrossCheckRows = uint32(rPos.hi - rPos.lo)
  stats.digest = mix64(stats.digest, posSum)

proc executeAllQueries*(v: PredVocab): QueryStats =
  var stats = QueryStats(digest: 0x5BA801_20261218'u64)
  runQuery1(v, stats)
  runQuery2Optional(v, stats)
  runQuery3CoAuthor(v, stats)
  runQuery4Chain(v, stats)
  runQuery5CrossCheck(v, stats)
  stats
