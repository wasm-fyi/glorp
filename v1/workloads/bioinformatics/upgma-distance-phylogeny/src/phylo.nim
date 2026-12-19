proc cLog(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc cSqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}

const
  MaxTaxa* = 48
  MsaLen* = 512
  MaxNodes* = MaxTaxa * 2
  NewickCap* = 4096

type
  TreeNode* = object
    left*: int32
    right*: int32
    leftLen*: float64
    rightLen*: float64
    height*: float64
    size*: int32
    taxonId*: int32

  PhyloWorkspace* = object
    msa*: array[MaxTaxa, array[MsaLen, uint8]]
    jcDist*: array[MaxTaxa, array[MaxTaxa, float64]]
    workDist*: array[MaxTaxa, array[MaxTaxa, float64]]
    cophDist*: array[MaxTaxa, array[MaxTaxa, float64]]
    active*: array[MaxTaxa, bool]
    clusterNode*: array[MaxTaxa, int32]
    nodes*: array[MaxNodes, TreeNode]
    numNodes*: int32
    rootNode*: int32
    newick*: array[NewickCap, char]
    newickLen*: int32

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  result = z xor (z shr 31)

proc mutateSeq(src: ptr array[MsaLen, uint8], dst: ptr array[MsaLen, uint8],
               mutPermille: int, rng: var uint64) =
  const bases = ['A'.uint8, 'C'.uint8, 'G'.uint8, 'T'.uint8]
  for i in 0 ..< MsaLen:
    let r = splitmix64(rng)
    let b = src[i]
    if b == '-'.uint8:
      dst[i] = b
    elif int(r mod 1000'u64) < mutPermille:
      var nb = bases[int((r shr 12) and 3'u64)]
      if nb == b:
        nb = bases[(int((r shr 12) and 3'u64) + 1) and 3]
      dst[i] = nb
    elif int((r shr 16) mod 1000'u64) < 6:
      # Small alignment gap insertion
      dst[i] = '-'.uint8
    else:
      dst[i] = b

proc generateEvolvingMsa*(ws: var PhyloWorkspace, nTaxa: int, seed: uint64) =
  const bases = ['A'.uint8, 'C'.uint8, 'G'.uint8, 'T'.uint8]
  var rng = seed

  # Generate ancestral root sequence
  var rootSeq: array[MsaLen, uint8]
  for i in 0 ..< MsaLen:
    let r = splitmix64(rng)
    if (r mod 128'u64) == 0'u64:
      rootSeq[i] = '-'.uint8
    else:
      rootSeq[i] = bases[int(r and 3'u64)]

  # Create 4 clade ancestors diverging from root (deep branches: 8-14% divergence)
  var clades: array[4, array[MsaLen, uint8]]
  for c in 0 ..< 4:
    mutateSeq(addr rootSeq, addr clades[c], 70 + c * 22, rng)

  # Subclade & leaf evolution (2-6% divergence within clades)
  var subClades: array[8, array[MsaLen, uint8]]
  for s in 0 ..< 8:
    mutateSeq(addr clades[s shr 1], addr subClades[s], 28 + (s and 1) * 18, rng)

  for t in 0 ..< nTaxa:
    let sc = t mod 8
    let rate = 12 + ((t div 8) * 9)
    mutateSeq(addr subClades[sc], addr ws.msa[t], rate, rng)

proc computeJukesCantorMatrix*(ws: var PhyloWorkspace, nTaxa: int) =
  for i in 0 ..< nTaxa:
    ws.jcDist[i][i] = 0.0
    ws.workDist[i][i] = 0.0
    for j in (i + 1) ..< nTaxa:
      var diff = 0
      var valid = 0
      for col in 0 ..< MsaLen:
        let a = ws.msa[i][col]
        let b = ws.msa[j][col]
        if a != '-'.uint8 and b != '-'.uint8:
          valid += 1
          if a != b:
            diff += 1
      var d = 0.0
      if valid > 0:
        var p = float64(diff) / float64(valid)
        if p > 0.745:
          p = 0.745
        if p > 0.0:
          d = -0.75 * cLog(1.0 - (4.0 / 3.0) * p)
          if d < 0.0:
            d = 0.0
      ws.jcDist[i][j] = d
      ws.jcDist[j][i] = d
      ws.workDist[i][j] = d
      ws.workDist[j][i] = d

proc buildUpgmaTree*(ws: var PhyloWorkspace, nTaxa: int) =
  for i in 0 ..< nTaxa:
    ws.active[i] = true
    ws.clusterNode[i] = int32(i)
    ws.nodes[i] = TreeNode(
      left: -1,
      right: -1,
      leftLen: 0.0,
      rightLen: 0.0,
      height: 0.0,
      size: 1,
      taxonId: int32(i)
    )
  ws.numNodes = int32(nTaxa)

  for step in 0 ..< (nTaxa - 1):
    var bestI = -1
    var bestJ = -1
    var minDist = 1e30

    for i in 0 ..< nTaxa:
      if not ws.active[i]:
        continue
      for j in (i + 1) ..< nTaxa:
        if not ws.active[j]:
          continue
        let d = ws.workDist[i][j]
        if d < minDist:
          minDist = d
          bestI = i
          bestJ = j

    let nodeIdx = ws.numNodes
    ws.numNodes += 1
    let leftIdx = ws.clusterNode[bestI]
    let rightIdx = ws.clusterNode[bestJ]
    let nI = ws.nodes[leftIdx].size
    let nJ = ws.nodes[rightIdx].size
    let newHeight = minDist * 0.5

    var lLen = newHeight - ws.nodes[leftIdx].height
    var rLen = newHeight - ws.nodes[rightIdx].height
    if lLen < 0.0: lLen = 0.0
    if rLen < 0.0: rLen = 0.0

    ws.nodes[nodeIdx] = TreeNode(
      left: leftIdx,
      right: rightIdx,
      leftLen: lLen,
      rightLen: rLen,
      height: newHeight,
      size: nI + nJ,
      taxonId: -1
    )

    # Update UPGMA weighted arithmetic mean distances into cluster slot bestI
    let totalSize = float64(nI + nJ)
    let wI = float64(nI) / totalSize
    let wJ = float64(nJ) / totalSize
    for k in 0 ..< nTaxa:
      if ws.active[k] and k != bestI and k != bestJ:
        let dNew = wI * ws.workDist[bestI][k] + wJ * ws.workDist[bestJ][k]
        ws.workDist[bestI][k] = dNew
        ws.workDist[k][bestI] = dNew

    ws.active[bestJ] = false
    ws.clusterNode[bestI] = nodeIdx

  ws.rootNode = ws.numNodes - 1

proc collectLeavesAndCoph(ws: var PhyloWorkspace, nodeIdx: int32,
                          leaves: var array[MaxTaxa, int32], count: var int) =
  let nd = ws.nodes[nodeIdx]
  if nd.left < 0 and nd.right < 0:
    leaves[count] = nd.taxonId
    count += 1
    return

  var lLeaves: array[MaxTaxa, int32]
  var rLeaves: array[MaxTaxa, int32]
  var lCnt = 0
  var rCnt = 0
  collectLeavesAndCoph(ws, nd.left, lLeaves, lCnt)
  collectLeavesAndCoph(ws, nd.right, rLeaves, rCnt)

  let cophVal = 2.0 * nd.height
  for i in 0 ..< lCnt:
    let a = lLeaves[i]
    leaves[count] = a
    count += 1
    for j in 0 ..< rCnt:
      let b = rLeaves[j]
      ws.cophDist[a][b] = cophVal
      ws.cophDist[b][a] = cophVal

  for j in 0 ..< rCnt:
    leaves[count] = rLeaves[j]
    count += 1

proc copheneticCorrelation*(ws: var PhyloWorkspace, nTaxa: int): float64 =
  for i in 0 ..< nTaxa:
    ws.cophDist[i][i] = 0.0
  var leaves: array[MaxTaxa, int32]
  var cnt = 0
  collectLeavesAndCoph(ws, ws.rootNode, leaves, cnt)

  var sumX = 0.0
  var sumY = 0.0
  var pairs = 0
  for i in 0 ..< nTaxa:
    for j in (i + 1) ..< nTaxa:
      sumX += ws.jcDist[i][j]
      sumY += ws.cophDist[i][j]
      pairs += 1

  let meanX = sumX / float64(pairs)
  let meanY = sumY / float64(pairs)
  var num = 0.0
  var varX = 0.0
  var varY = 0.0
  for i in 0 ..< nTaxa:
    for j in (i + 1) ..< nTaxa:
      let dx = ws.jcDist[i][j] - meanX
      let dy = ws.cophDist[i][j] - meanY
      num += dx * dy
      varX += dx * dx
      varY += dy * dy

  let denom = cSqrt(varX * varY)
  if denom <= 1e-12:
    return 1.0
  result = num / denom

proc appendChar(ws: var PhyloWorkspace, ch: char) {.inline.} =
  if ws.newickLen < NewickCap:
    ws.newick[ws.newickLen] = ch
    ws.newickLen += 1

proc appendUint(ws: var PhyloWorkspace, v: int, minDigits: int) =
  var buf: array[12, char]
  var k = 0
  var val = v
  if val == 0:
    buf[k] = '0'
    k += 1
  else:
    while val > 0:
      buf[k] = char(ord('0') + (val mod 10))
      val = val div 10
      k += 1
  while k < minDigits:
    buf[k] = '0'
    k += 1
  while k > 0:
    k -= 1
    appendChar(ws, buf[k])

proc appendFixed4(ws: var PhyloWorkspace, x: float64) =
  let scaled = int64(x * 10000.0 + 0.5)
  let intPart = int(scaled div 10000)
  let fracPart = int(scaled mod 10000)
  appendUint(ws, intPart, 1)
  appendChar(ws, '.')
  appendUint(ws, fracPart, 4)

proc serializeNewickRec(ws: var PhyloWorkspace, nodeIdx: int32) =
  let nd = ws.nodes[nodeIdx]
  if nd.left < 0 and nd.right < 0:
    appendChar(ws, 'T')
    appendUint(ws, int(nd.taxonId), 2)
    return
  appendChar(ws, '(')
  serializeNewickRec(ws, nd.left)
  appendChar(ws, ':')
  appendFixed4(ws, nd.leftLen)
  appendChar(ws, ',')
  serializeNewickRec(ws, nd.right)
  appendChar(ws, ':')
  appendFixed4(ws, nd.rightLen)
  appendChar(ws, ')')

proc serializeNewick*(ws: var PhyloWorkspace): bool =
  ws.newickLen = 0
  serializeNewickRec(ws, ws.rootNode)
  appendChar(ws, ';')

  # Validate balanced parentheses in emitted Newick string
  var depth = 0
  for i in 0 ..< ws.newickLen:
    let ch = ws.newick[i]
    if ch == '(': depth += 1
    elif ch == ')':
      depth -= 1
      if depth < 0: return false
  result = (depth == 0) and (ws.newickLen > 4) and (ws.newick[ws.newickLen - 1] == ';')
