const
  NumTagged* = 6
  BimodalBits* = 12
  BimodalSize* = 1 shl BimodalBits
  TableBits* = 9
  TableSize* = 1 shl TableBits
  HistLenMax* = 256
  TagWidth* = 11
  TagMask* = (1'u16 shl TagWidth) - 1'u16

  GeomHistLens*: array[NumTagged, int32] = [5'i32, 11'i32, 22'i32, 44'i32, 89'i32, 178'i32]

proc tage_age_u_simd*(uArr: ptr uint8; count: csize_t; mask: uint8) {.importc, cdecl.}
proc tage_simd_digest*(data: ptr uint8; len: csize_t; seed: uint32): uint64 {.importc, cdecl.}

type
  FoldedCsr* = object
    val*: uint32
    origLen*: int32
    compLen*: int32
    outMask*: uint32

  TageStats* = object
    branches*: uint32
    mispreds*: uint32
    providerHits*: array[NumTagged + 1, uint32]
    allocs*: uint32
    altOverrides*: uint32
    agingEvents*: uint32

  TagePredictor* = object
    bimodal*: seq[uint8]       # 2-bit saturating counters (0..3)
    ctrs*: seq[int8]           # NumTagged * TableSize, signed 3-bit (-4..3)
    tags*: seq[uint16]         # NumTagged * TableSize
    useful*: seq[uint8]        # NumTagged * TableSize (0..3)
    ghist*: seq[uint8]         # circular global history bits (0 or 1)
    ghistHead*: int32
    phist*: uint32
    csrIdx*: array[NumTagged, FoldedCsr]
    csrTag0*: array[NumTagged, FoldedCsr]
    csrTag1*: array[NumTagged, FoldedCsr]
    useAltOnNa*: array[16, int8] # 4-bit signed counters (-8..7)
    tick*: uint32
    agePhase*: uint8
    lfsr*: uint32
    stats*: TageStats

proc initCsr(origLen, compLen: int32): FoldedCsr =
  result.val = 0'u32
  result.origLen = origLen
  result.compLen = compLen
  result.outMask = (1'u32 shl compLen) - 1'u32

proc updateCsr(c: var FoldedCsr; newBit: uint32; oldBit: uint32) {.inline.} =
  var v = (c.val shl 1) or newBit
  let carry = (v shr c.compLen) and 1'u32
  v = (v and c.outMask) xor carry
  let outPos = c.origLen mod c.compLen
  v = v xor (oldBit shl outPos)
  c.val = v and c.outMask

proc newTagePredictor*(): TagePredictor =
  result.bimodal = newSeq[uint8](BimodalSize)
  for i in 0 ..< BimodalSize:
    result.bimodal[i] = 2'u8
  let totalEntries = NumTagged * TableSize
  result.ctrs = newSeq[int8](totalEntries)
  result.tags = newSeq[uint16](totalEntries)
  result.useful = newSeq[uint8](totalEntries)
  result.ghist = newSeq[uint8](HistLenMax)
  result.ghistHead = 0
  result.phist = 0'u32
  result.tick = 0'u32
  result.agePhase = 0'u8
  result.lfsr = 0xACE13579'u32
  for i in 0 ..< 16:
    result.useAltOnNa[i] = 0'i8
  for t in 0 ..< NumTagged:
    result.csrIdx[t] = initCsr(GeomHistLens[t], TableBits)
    result.csrTag0[t] = initCsr(GeomHistLens[t], TagWidth)
    result.csrTag1[t] = initCsr(GeomHistLens[t], TagWidth - 1)

proc nextRand(p: var TagePredictor): uint32 {.inline.} =
  var x = p.lfsr
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  p.lfsr = x
  result = x

proc computeIndex(p: TagePredictor; pc: uint32; t: int): int {.inline.} =
  let shifted = pc shr 2
  let h = p.csrIdx[t].val
  let ph = p.phist xor (p.phist shr uint32(t + 1))
  let raw = shifted xor (shifted shr uint32(TableBits - t)) xor h xor ph
  result = int(raw and uint32(TableSize - 1))

proc computeTag(p: TagePredictor; pc: uint32; t: int): uint16 {.inline.} =
  let shifted = pc shr 2
  let tag = shifted xor p.csrTag0[t].val xor (p.csrTag1[t].val shl 1)
  result = uint16(tag and uint32(TagMask))

type
  PredResult* = object
    pred*: bool
    providerPred*: bool
    altPred*: bool
    provider*: int32   # -1 = bimodal, 0..5 = tagged table
    altTable*: int32
    indices*: array[NumTagged, int32]
    tags*: array[NumTagged, uint16]
    bimodalIdx*: int32

proc predict*(p: var TagePredictor; pc: uint32): PredResult =
  let bIdx = int((pc shr 2) and uint32(BimodalSize - 1))
  result.bimodalIdx = int32(bIdx)
  let basePred = p.bimodal[bIdx] >= 2'u8

  var prov: int32 = -1
  var alt: int32 = -1

  for t in countdown(NumTagged - 1, 0):
    let idx = p.computeIndex(pc, t)
    let tag = p.computeTag(pc, t)
    result.indices[t] = int32(idx)
    result.tags[t] = tag
    let off = t * TableSize + idx
    if p.tags[off] == tag:
      if prov < 0:
        prov = int32(t)
      elif alt < 0:
        alt = int32(t)

  result.provider = prov
  result.altTable = alt

  if alt >= 0:
    let aOff = int(alt) * TableSize + int(result.indices[alt])
    result.altPred = p.ctrs[aOff] >= 0'i8
  else:
    result.altPred = basePred

  if prov >= 0:
    let pOff = int(prov) * TableSize + int(result.indices[prov])
    let c = p.ctrs[pOff]
    result.providerPred = c >= 0'i8
    let weak = (c == 0'i8) or (c == -1'i8)
    let useAltIdx = int((pc shr 2) and 15'u32)
    if weak and p.useAltOnNa[useAltIdx] >= 0'i8:
      result.pred = result.altPred
      if result.pred != result.providerPred:
        p.stats.altOverrides += 1'u32
    else:
      result.pred = result.providerPred
  else:
    result.providerPred = basePred
    result.pred = basePred

proc updateCtr3(c: var int8; taken: bool) {.inline.} =
  if taken:
    if c < 3'i8: c += 1'i8
  else:
    if c > -4'i8: c -= 1'i8

proc update*(p: var TagePredictor; pc: uint32; taken: bool; pr: PredResult) =
  p.stats.branches += 1'u32
  let mispred = (pr.pred != taken)
  if mispred:
    p.stats.mispreds += 1'u32

  if pr.provider >= 0:
    p.stats.providerHits[int(pr.provider) + 1] += 1'u32
  else:
    p.stats.providerHits[0] += 1'u32

  # Update useAltOnNa when provider is newly allocated (weak) and disagrees with alt
  if pr.provider >= 0:
    let pOff = int(pr.provider) * TableSize + int(pr.indices[pr.provider])
    let c = p.ctrs[pOff]
    let weak = (c == 0'i8) or (c == -1'i8)
    if weak and (pr.providerPred != pr.altPred):
      let uaIdx = int((pc shr 2) and 15'u32)
      if pr.altPred == taken:
        if p.useAltOnNa[uaIdx] < 7'i8: p.useAltOnNa[uaIdx] += 1'i8
      else:
        if p.useAltOnNa[uaIdx] > -8'i8: p.useAltOnNa[uaIdx] -= 1'i8

  # Allocation on misprediction if provider < longest table
  if mispred and pr.provider < int32(NumTagged - 1):
    let startT = int(pr.provider) + 1
    var availCount = 0
    var availTables: array[NumTagged, int32]
    for t in startT ..< NumTagged:
      let off = t * TableSize + int(pr.indices[t])
      if p.useful[off] == 0'u8:
        availTables[availCount] = int32(t)
        availCount += 1

    if availCount == 0:
      for t in startT ..< NumTagged:
        let off = t * TableSize + int(pr.indices[t])
        if p.useful[off] > 0'u8:
          p.useful[off] -= 1'u8
    else:
      let r = p.nextRand()
      var pick = 0
      if availCount >= 2 and (r and 3'u32) == 0'u32:
        pick = 1
      let allocT = int(availTables[pick])
      let off = allocT * TableSize + int(pr.indices[allocT])
      p.tags[off] = pr.tags[allocT]
      p.ctrs[off] = if taken: 0'i8 else: -1'i8
      p.useful[off] = 0'u8
      p.stats.allocs += 1'u32

  # Update provider / bimodal counter
  if pr.provider >= 0:
    let pOff = int(pr.provider) * TableSize + int(pr.indices[pr.provider])
    let wasWeak = (p.ctrs[pOff] == 0'i8) or (p.ctrs[pOff] == -1'i8)
    updateCtr3(p.ctrs[pOff], taken)
    if wasWeak:
      if pr.altTable >= 0:
        let aOff = int(pr.altTable) * TableSize + int(pr.indices[pr.altTable])
        updateCtr3(p.ctrs[aOff], taken)
      else:
        let bi = int(pr.bimodalIdx)
        if taken:
          if p.bimodal[bi] < 3'u8: p.bimodal[bi] += 1'u8
        else:
          if p.bimodal[bi] > 0'u8: p.bimodal[bi] -= 1'u8

    if pr.providerPred != pr.altPred:
      if pr.providerPred == taken:
        if p.useful[pOff] < 3'u8: p.useful[pOff] += 1'u8
      else:
        if p.useful[pOff] > 0'u8: p.useful[pOff] -= 1'u8
  else:
    let bi = int(pr.bimodalIdx)
    if taken:
      if p.bimodal[bi] < 3'u8: p.bimodal[bi] += 1'u8
    else:
      if p.bimodal[bi] > 0'u8: p.bimodal[bi] -= 1'u8

  # Periodic useful-bit aging via SIMD128
  p.tick += 1'u32
  if (p.tick and 4095'u32) == 0'u32:
    let mask = if (p.agePhase and 1'u8) == 0'u8: 0x01'u8 else: 0x03'u8
    tage_age_u_simd(addr p.useful[0], csize_t(p.useful.len), mask)
    p.agePhase += 1'u8
    p.stats.agingEvents += 1'u32

  # Advance global history and folded CSRs
  let newBit = if taken: 1'u32 else: 0'u32
  for t in 0 ..< NumTagged:
    let oldPos = (int(p.ghistHead) - int(GeomHistLens[t]) + HistLenMax) mod HistLenMax
    let oldBit = uint32(p.ghist[oldPos])
    updateCsr(p.csrIdx[t], newBit, oldBit)
    updateCsr(p.csrTag0[t], newBit, oldBit)
    updateCsr(p.csrTag1[t], newBit, oldBit)

  p.ghist[int(p.ghistHead)] = uint8(newBit)
  p.ghistHead = (p.ghistHead + 1'i32) mod int32(HistLenMax)
  p.phist = ((p.phist shl 1) xor ((pc shr 2) and 1'u32)) and 0xFFFF'u32
