## Gardiner-Frommer sliding-window GC% and Obs/Exp CpG-island scanner using O(1) prefix sums.

const
  MaxSeqLen* = 16384
  MaxIslands* = 256
  WindowSize* = 200

type
  CpGIsland* = object
    startPos*: int32
    endPos*: int32
    gcPermille*: int32
    obsExpPermille*: int32
    cpgCount*: int32

  CpGScanner* = object
    seqBuf*: array[MaxSeqLen, uint8]
    prefC*: array[MaxSeqLen + 1, int32]
    prefG*: array[MaxSeqLen + 1, int32]
    prefValid*: array[MaxSeqLen + 1, int32]
    prefCpG*: array[MaxSeqLen + 1, int32]
    islands*: array[MaxIslands, CpGIsland]
    seqLen*: int32
    islandCount*: int32
    qualifyingWindows*: int32

proc buildPrefixSums*(sc: var CpGScanner) =
  let n = int(sc.seqLen)
  sc.prefC[0] = 0
  sc.prefG[0] = 0
  sc.prefValid[0] = 0
  sc.prefCpG[0] = 0

  var prevIsC = false
  for i in 0 ..< n:
    let ch = sc.seqBuf[i]
    let isC = (ch == uint8('C') or ch == uint8('c'))
    let isG = (ch == uint8('G') or ch == uint8('g'))
    let isValid = isC or isG or ch == uint8('A') or ch == uint8('a') or ch == uint8('T') or ch == uint8('t')
    let isCpG = prevIsC and isG

    sc.prefC[i + 1] = sc.prefC[i] + (if isC: 1'i32 else: 0'i32)
    sc.prefG[i + 1] = sc.prefG[i] + (if isG: 1'i32 else: 0'i32)
    sc.prefValid[i + 1] = sc.prefValid[i] + (if isValid: 1'i32 else: 0'i32)
    sc.prefCpG[i + 1] = sc.prefCpG[i] + (if isCpG: 1'i32 else: 0'i32)
    prevIsC = isC

proc windowStats(sc: CpGScanner; l, r: int; cCnt, gCnt, validCnt, cpgCnt: var int32) {.inline.} =
  cCnt = sc.prefC[r] - sc.prefC[l]
  gCnt = sc.prefG[r] - sc.prefG[l]
  validCnt = sc.prefValid[r] - sc.prefValid[l]
  cpgCnt = sc.prefCpG[r] - sc.prefCpG[l + 1]

proc scanCpGIslands*(sc: var CpGScanner) =
  ## Scans all 200bp windows for GC >= 50% and Obs/Exp CpG >= 0.60, merging overlapping hits.
  sc.buildPrefixSums()
  sc.islandCount = 0
  sc.qualifyingWindows = 0

  let n = int(sc.seqLen)
  if n < WindowSize:
    return

  var inIsland = false
  var curStart = 0
  var curEnd = 0

  for l in 0 .. (n - WindowSize):
    let r = l + WindowSize
    var cCnt, gCnt, validCnt, cpgCnt: int32
    sc.windowStats(l, r, cCnt, gCnt, validCnt, cpgCnt)

    # Gardiner-Frommer criteria:
    # 1. Valid (non-N) bases == 200
    # 2. GC >= 50%: (C + G) * 2 >= valid
    # 3. Obs/Exp = (CpG * valid) / (C * G) >= 0.60  <=>  CpG * valid * 5 >= C * G * 3
    var qualifies = false
    if validCnt == WindowSize and cCnt > 0 and gCnt > 0:
      if (cCnt + gCnt) * 2 >= validCnt:
        let lhs = int64(cpgCnt) * int64(validCnt) * 5'i64
        let rhs = int64(cCnt) * int64(gCnt) * 3'i64
        if lhs >= rhs:
          qualifies = true

    if qualifies:
      inc sc.qualifyingWindows
      if not inIsland:
        inIsland = true
        curStart = l
        curEnd = r
      elif l <= curEnd:
        curEnd = r
      else:
        if sc.islandCount < MaxIslands:
          var ic, ig, iv, icpg: int32
          sc.windowStats(curStart, curEnd, ic, ig, iv, icpg)
          let idx = int(sc.islandCount)
          sc.islands[idx].startPos = int32(curStart)
          sc.islands[idx].endPos = int32(curEnd)
          sc.islands[idx].gcPermille = int32((int64(ic + ig) * 1000'i64) div int64(iv))
          sc.islands[idx].obsExpPermille = int32((int64(icpg) * int64(iv) * 1000'i64) div (int64(ic) * int64(ig)))
          sc.islands[idx].cpgCount = icpg
          inc sc.islandCount
        curStart = l
        curEnd = r

  if inIsland and sc.islandCount < MaxIslands:
    var ic, ig, iv, icpg: int32
    sc.windowStats(curStart, curEnd, ic, ig, iv, icpg)
    let idx = int(sc.islandCount)
    sc.islands[idx].startPos = int32(curStart)
    sc.islands[idx].endPos = int32(curEnd)
    sc.islands[idx].gcPermille = int32((int64(ic + ig) * 1000'i64) div int64(iv))
    sc.islands[idx].obsExpPermille = int32((int64(icpg) * int64(iv) * 1000'i64) div (int64(ic) * int64(ig)))
    sc.islands[idx].cpgCount = icpg
    inc sc.islandCount

proc nextRng(s: var uint64): uint32 {.inline.} =
  s = s * 6364136223846793005'u64 + 1442695040888963407'u64
  uint32(s shr 32)

proc generateChromosomeContig*(sc: var CpGScanner; seed: uint64; length: int; contigIdx: int) =
  ## Synthesizes genomic DNA with CpG-depleted background, planted promoter CpG islands,
  ## GC-rich non-CpG segments (high GC% but depleted Obs/Exp), and N-mask gaps.
  let n = if length > MaxSeqLen: MaxSeqLen else: length
  sc.seqLen = int32(n)
  var rng = seed

  # 1. CpG-depleted mammalian-like background (42% GC, C followed by G suppressed)
  var prevC = false
  for i in 0 ..< n:
    let r = nextRng(rng) mod 100'u32
    var ch: uint8
    if prevC and r < 40'u32:
      # Methylated CpG -> TpG deamination bias
      ch = uint8('T')
    elif r < 29'u32:
      ch = uint8('A')
    elif r < 58'u32:
      ch = uint8('T')
    elif r < 79'u32:
      ch = uint8('C')
    else:
      ch = uint8('G')
    sc.seqBuf[i] = ch
    prevC = (ch == uint8('C'))

  # 2. Plant authentic promoter CpG islands (GC ~ 65%, Obs/Exp ~ 0.85..1.10)
  for k in 0 ..< 6:
    let islandStart = 600 + k * 2300 + (contigIdx * 130)
    let islandLen = 320 + (k mod 3) * 140
    if islandStart + islandLen >= n:
      break
    var i = islandStart
    while i < islandStart + islandLen:
      let r = nextRng(rng) mod 100'u32
      if r < 24'u32 and i + 1 < islandStart + islandLen:
        sc.seqBuf[i] = uint8('C')
        sc.seqBuf[i + 1] = uint8('G')
        i += 2
      elif r < 46'u32:
        sc.seqBuf[i] = uint8('G')
        inc i
      elif r < 68'u32:
        sc.seqBuf[i] = uint8('C')
        inc i
      elif r < 84'u32:
        sc.seqBuf[i] = uint8('A')
        inc i
      else:
        sc.seqBuf[i] = uint8('T')
        inc i

  # 3. Plant a GC-rich but CpG-depleted false-positive trap (65% GC, zero CG pairs)
  let trapStart = 1650
  if trapStart + 350 < n:
    for i in 0 ..< 350:
      let r = nextRng(rng) mod 100'u32
      if r < 33'u32:
        sc.seqBuf[trapStart + i] = uint8('G')
      elif r < 66'u32:
        sc.seqBuf[trapStart + i] = uint8('C')
      elif r < 83'u32:
        sc.seqBuf[trapStart + i] = uint8('A')
      else:
        sc.seqBuf[trapStart + i] = uint8('T')
      # Break any accidental CG dinucleotide
      if i > 0 and sc.seqBuf[trapStart + i - 1] == uint8('C') and sc.seqBuf[trapStart + i] == uint8('G'):
        sc.seqBuf[trapStart + i] = uint8('C')

  # 4. Plant an N-gap centromeric spacer
  let gapStart = 8100
  if gapStart + 120 < n:
    for i in gapStart ..< (gapStart + 120):
      sc.seqBuf[i] = uint8('N')
