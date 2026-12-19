import cpg

var
  gScanner: CpGScanner

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKat(): bool =
  # 1. Pure 220bp alternating "CGCG..." -> 100% GC, Obs/Exp ~ 2.0 -> 1 island [0, 220)
  gScanner.seqLen = 220
  for i in 0 ..< 220:
    gScanner.seqBuf[i] = if (i and 1) == 0: uint8('C') else: uint8('G')
  gScanner.scanCpGIslands()
  if gScanner.islandCount != 1 or gScanner.qualifyingWindows != 21:
    return false
  if gScanner.islands[0].startPos != 0 or gScanner.islands[0].endPos != 220:
    return false
  if gScanner.islands[0].gcPermille != 1000:
    return false

  # 2. High GC (100%) but CpG-depleted ("GGGG...CCCC...") -> only 0 CGs -> 0 islands!
  gScanner.seqLen = 240
  for i in 0 ..< 120:
    gScanner.seqBuf[i] = uint8('G')
  for i in 120 ..< 240:
    gScanner.seqBuf[i] = uint8('C')
  gScanner.scanCpGIslands()
  if gScanner.islandCount != 0 or gScanner.qualifyingWindows != 0:
    return false

  # 3. AT-rich sequence -> 0 islands
  gScanner.seqLen = 240
  for i in 0 ..< 240:
    gScanner.seqBuf[i] = if (i and 1) == 0: uint8('A') else: uint8('T')
  gScanner.scanCpGIslands()
  if gScanner.islandCount != 0:
    return false

  true

proc benchmark(): uint64 {.exportc.} =
  if not verifyKat():
    return 0xDEAD0001'u64

  var h = 14695981039346656037'u64
  let seeds = [
    0x9E3779B97F4A7C15'u64,
    0xBF58476D1CE4E5B9'u64,
    0x94D049BB133111EB'u64
  ]

  for c in 0 ..< 3:
    gScanner.generateChromosomeContig(seeds[c], 15000, c)
    gScanner.scanCpGIslands()

    h = fnv64(h, uint64(gScanner.islandCount))
    h = fnv64(h, uint64(gScanner.qualifyingWindows))
    for i in 0 ..< int(gScanner.islandCount):
      let isl = gScanner.islands[i]
      h = fnv64(h, uint64(isl.startPos))
      h = fnv64(h, uint64(isl.endPos))
      h = fnv64(h, uint64(isl.gcPermille))
      h = fnv64(h, uint64(isl.obsExpPermille))
      h = fnv64(h, uint64(isl.cpgCount))

  result = h
