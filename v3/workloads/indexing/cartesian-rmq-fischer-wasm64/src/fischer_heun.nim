const
  N* = 32768
  B* = 8
  BShift* = 3
  NumBlocks* = N div B # 4096
  CatalanB* = 1430     # C_8 = 1430 canonical Cartesian trees
  LogMax* = 12         # 2^12 = 4096

type
  RmqIndex* = object
    arr*: array[N, int32]
    blockType*: array[NumBlocks, uint16]
    blockMinIdx*: array[NumBlocks, int32]
    # Sparse Table storing global element indices (tie-broken leftmost)
    st*: array[LogMax + 1, array[NumBlocks, int32]]
    log2Tab*: array[NumBlocks + 1, uint8]
    # Catalan ballot table dp[u][v] for u <= v <= B
    ballot*: array[B + 1, array[B + 1, uint16]]
    # Lazy-populated Four-Russians LUT: lut[typeId][l][r] -> offset in 0..7
    lut*: array[CatalanB, array[B, array[B, uint8]]]
    lutReady*: array[CatalanB, uint8]
    distinctTypes*: int32

var gIdx*: RmqIndex

proc initBallotTable(idx: var RmqIndex) =
  for v in 0 .. B:
    idx.ballot[0][v] = 1'u16
  for u in 1 .. B:
    for v in u .. B:
      var ways = idx.ballot[u - 1][v]
      if u < v:
        ways += idx.ballot[u][v - 1]
      idx.ballot[u][v] = ways

proc initLogTable(idx: var RmqIndex) =
  idx.log2Tab[1] = 0'u8
  for i in 2 .. NumBlocks:
    idx.log2Tab[i] = idx.log2Tab[i shr 1] + 1'u8

proc classifyMicroBlock(idx: var RmqIndex, base: int32): uint16 {.inline.} =
  # Exact Fischer-Heun stack-trace bijection onto [0, C_8 - 1] = [0, 1429]
  var stack: array[B, int32]
  var sp = 0
  var u = B # remaining pushes
  var v = B # remaining pops
  var rank: uint32 = 0

  for i in 0 ..< B:
    let cur = idx.arr[base + int32(i)]
    while sp > 0 and stack[sp - 1] > cur:
      dec sp
      if u > 0:
        rank += uint32(idx.ballot[u - 1][v])
      dec v
    stack[sp] = cur
    inc sp
    dec u

  # Remaining pops at end have u == 0, so ballot contribution is 0
  uint16(rank)

proc populateBlockLut(idx: var RmqIndex, tid: uint16, base: int32) =
  idx.lutReady[tid] = 1'u8
  inc idx.distinctTypes
  for l in 0 ..< B:
    var bestOff = uint8(l)
    var bestVal = idx.arr[base + int32(l)]
    idx.lut[tid][l][l] = bestOff
    for r in (l + 1) ..< B:
      let val = idx.arr[base + int32(r)]
      if val < bestVal:
        bestVal = val
        bestOff = uint8(r)
      idx.lut[tid][l][r] = bestOff

proc buildFischerHeun*(idx: var RmqIndex) =
  idx.distinctTypes = 0
  for i in 0 ..< CatalanB:
    idx.lutReady[i] = 0'u8
  idx.initBallotTable()
  idx.initLogTable()

  for b in 0 ..< NumBlocks:
    let base = int32(b shl BShift)
    let tid = idx.classifyMicroBlock(base)
    idx.blockType[b] = tid
    if idx.lutReady[tid] == 0'u8:
      idx.populateBlockLut(tid, base)
    let minOff = int32(idx.lut[tid][0][B - 1])
    let gMin = base + minOff
    idx.blockMinIdx[b] = gMin
    idx.st[0][b] = gMin

  # Build Sparse Table over NumBlocks macro-block minima
  for k in 1 .. LogMax:
    let half = 1 shl (k - 1)
    let limit = NumBlocks - (1 shl k)
    for m in 0 .. limit:
      let i1 = idx.st[k - 1][m]
      let i2 = idx.st[k - 1][m + half]
      if idx.arr[i1] <= idx.arr[i2]:
        idx.st[k][m] = i1
      else:
        idx.st[k][m] = i2

proc queryRMQ*(idx: RmqIndex, l, r: int32): int32 {.inline.} =
  let bL = l shr BShift
  let bR = r shr BShift
  let offL = l and (B - 1)
  let offR = r and (B - 1)

  if bL == bR:
    let tid = idx.blockType[bL]
    return (bL shl BShift) + int32(idx.lut[tid][offL][offR])

  let tidL = idx.blockType[bL]
  let tidR = idx.blockType[bR]
  var bestIdx = (bL shl BShift) + int32(idx.lut[tidL][offL][B - 1])
  var bestVal = idx.arr[bestIdx]

  if bL + 1 <= bR - 1:
    let span = bR - bL - 1
    let k = int(idx.log2Tab[span])
    let m1 = idx.st[k][bL + 1]
    let m2 = idx.st[k][bR - (1'i32 shl k)]
    let v1 = idx.arr[m1]
    let v2 = idx.arr[m2]
    let macroIdx = if v1 <= v2: m1 else: m2
    let macroVal = idx.arr[macroIdx]
    if macroVal < bestVal or (macroVal == bestVal and macroIdx < bestIdx):
      bestVal = macroVal
      bestIdx = macroIdx

  let candR = (bR shl BShift) + int32(idx.lut[tidR][0][offR])
  let valR = idx.arr[candR]
  if valR < bestVal or (valR == bestVal and candR < bestIdx):
    bestIdx = candR
  bestIdx
