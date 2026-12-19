{.push checks: off.}

import bv_dag

# AIG representation:
# Literal = (nodeId shl 1) or invBit
# nodeId 0 is reserved for constant FALSE (lit 0 = false, lit 1 = true).
# Nodes >= 1 are either primary inputs (varIdx >= 0) or AND gates (lhs, rhs).

const
  AIG_FALSE* = 0'u32
  AIG_TRUE* = 1'u32

type
  AigNode* = object
    isInput*: bool
    lhs*: uint32
    rhs*: uint32

  AigBuilder* = object
    nodes*: seq[AigNode]
    strash*: seq[uint32]  # nodeId + 1
    numInputs*: int32

  CnfProblem* = object
    numVars*: int32
    clauses*: seq[seq[int32]]

proc initAig*(hashPow2: int = 16384): AigBuilder =
  result.nodes = @[AigNode(isInput: true, lhs: 0, rhs: 0)] # node 0 = const0
  result.strash = newSeq[uint32](hashPow2)
  result.numInputs = 0

proc aigNot*(l: uint32): uint32 {.inline.} =
  l xor 1'u32

proc aigInput*(b: var AigBuilder): uint32 =
  let id = uint32(b.nodes.len)
  b.nodes.add(AigNode(isInput: true, lhs: uint32(b.numInputs), rhs: 0))
  b.numInputs += 1
  id shl 1

proc hashAnd(a, b: uint32): uint64 {.inline.} =
  var h = uint64(a) * 0x9E3779B97F4A7C15'u64
  h = (h xor uint64(b)) * 0xBF58476D1CE4E5B9'u64
  h xor (h shr 31)

proc rehash(b: var AigBuilder) =
  let newCap = b.strash.len * 2
  b.strash = newSeq[uint32](newCap)
  let mask = newCap - 1
  for id in 1 ..< b.nodes.len:
    let n = b.nodes[id]
    if n.isInput: continue
    var idx = int(hashAnd(n.lhs, n.rhs) and uint64(mask))
    while b.strash[idx] != 0:
      idx = (idx + 1) and mask
    b.strash[idx] = uint32(id + 1)

proc aigAnd*(b: var AigBuilder, l0, l1: uint32): uint32 =
  var x = l0
  var y = l1
  if x == AIG_FALSE or y == AIG_FALSE: return AIG_FALSE
  if x == AIG_TRUE: return y
  if y == AIG_TRUE: return x
  if x == y: return x
  if (x xor y) == 1'u32: return AIG_FALSE
  if x > y: swap(x, y)

  if (b.nodes.len + 1) * 2 >= b.strash.len:
    b.rehash()
  let mask = b.strash.len - 1
  var idx = int(hashAnd(x, y) and uint64(mask))
  while b.strash[idx] != 0:
    let id = b.strash[idx] - 1
    let n = b.nodes[id]
    if not n.isInput and n.lhs == x and n.rhs == y:
      return id shl 1
    idx = (idx + 1) and mask

  let id = uint32(b.nodes.len)
  b.nodes.add(AigNode(isInput: false, lhs: x, rhs: y))
  b.strash[idx] = id + 1
  id shl 1

proc aigOr*(b: var AigBuilder, x, y: uint32): uint32 {.inline.} =
  aigNot(b.aigAnd(aigNot(x), aigNot(y)))

proc aigXor*(b: var AigBuilder, x, y: uint32): uint32 {.inline.} =
  let a = b.aigAnd(x, aigNot(y))
  let c = b.aigAnd(aigNot(x), y)
  b.aigOr(a, c)

proc aigIte*(b: var AigBuilder, c, t, f: uint32): uint32 {.inline.} =
  let a = b.aigAnd(c, t)
  let d = b.aigAnd(aigNot(c), f)
  b.aigOr(a, d)

proc constBits(v: uint64, w: int32): seq[uint32] =
  result = newSeq[uint32](w)
  for i in 0 ..< w:
    result[i] = if ((v shr i) and 1'u64) != 0: AIG_TRUE else: AIG_FALSE

proc addBits(b: var AigBuilder, x, y: seq[uint32], cin: uint32 = AIG_FALSE): seq[uint32] =
  let w = x.len
  result = newSeq[uint32](w)
  var c = cin
  for i in 0 ..< w:
    let axorb = b.aigXor(x[i], y[i])
    result[i] = b.aigXor(axorb, c)
    let g = b.aigAnd(x[i], y[i])
    let p = b.aigAnd(axorb, c)
    c = b.aigOr(g, p)

proc negBits(b: var AigBuilder, x: seq[uint32]): seq[uint32] =
  var inv = newSeq[uint32](x.len)
  var zeros = newSeq[uint32](x.len)
  for i in 0 ..< x.len:
    inv[i] = aigNot(x[i])
    zeros[i] = AIG_FALSE
  b.addBits(inv, zeros, AIG_TRUE)

proc subBits(b: var AigBuilder, x, y: seq[uint32]): seq[uint32] =
  var inv = newSeq[uint32](y.len)
  for i in 0 ..< y.len:
    inv[i] = aigNot(y[i])
  b.addBits(x, inv, AIG_TRUE)

proc mulBits(b: var AigBuilder, x, y: seq[uint32]): seq[uint32] =
  let w = x.len
  result = newSeq[uint32](w)
  for i in 0 ..< w: result[i] = AIG_FALSE
  for i in 0 ..< w:
    if y[i] == AIG_FALSE:
      continue
    var shifted = newSeq[uint32](w)
    for k in 0 ..< i: shifted[k] = AIG_FALSE
    for k in i ..< w:
      shifted[k] = b.aigAnd(x[k - i], y[i])
    result = b.addBits(result, shifted)

proc shlConst(x: seq[uint32], k: int): seq[uint32] =
  let w = x.len
  result = newSeq[uint32](w)
  for i in 0 ..< w:
    result[i] = if i >= k: x[i - k] else: AIG_FALSE

proc lshrConst(x: seq[uint32], k: int): seq[uint32] =
  let w = x.len
  result = newSeq[uint32](w)
  for i in 0 ..< w:
    result[i] = if i + k < w: x[i + k] else: AIG_FALSE

proc ashrConst(x: seq[uint32], k: int): seq[uint32] =
  let w = x.len
  result = newSeq[uint32](w)
  let signBit = x[w - 1]
  for i in 0 ..< w:
    result[i] = if i + k < w: x[i + k] else: signBit

proc barrelShift(b: var AigBuilder, x, sh: seq[uint32], kind: int): seq[uint32] =
  let w = x.len
  var cur = x
  var p = 0
  while (1 shl p) < w and p < sh.len:
    let step = 1 shl p
    let shifted =
      if kind == 0: shlConst(cur, step)
      elif kind == 1: lshrConst(cur, step)
      else: ashrConst(cur, step)
    for i in 0 ..< w:
      cur[i] = b.aigIte(sh[p], shifted[i], cur[i])
    p += 1
  # If any upper shift bits >= log2(w) are 1, clamp output
  var over = AIG_FALSE
  for j in p ..< sh.len:
    over = b.aigOr(over, sh[j])
  if over != AIG_FALSE:
    let fill = if kind == 2: x[w - 1] else: AIG_FALSE
    for i in 0 ..< w:
      cur[i] = b.aigIte(over, fill, cur[i])
  cur

proc eqBits(b: var AigBuilder, x, y: seq[uint32]): uint32 =
  var acc = AIG_TRUE
  for i in 0 ..< x.len:
    let bitEq = aigNot(b.aigXor(x[i], y[i]))
    acc = b.aigAnd(acc, bitEq)
  acc

proc ultBits(b: var AigBuilder, x, y: seq[uint32]): uint32 =
  # x < y iff borrow out of (x - y)
  var lt = AIG_FALSE
  for i in 0 ..< x.len:
    let nxAndY = b.aigAnd(aigNot(x[i]), y[i])
    let eq = aigNot(b.aigXor(x[i], y[i]))
    let eqAndLt = b.aigAnd(eq, lt)
    lt = b.aigOr(nxAndY, eqAndLt)
  lt

proc sltBits(b: var AigBuilder, x, y: seq[uint32]): uint32 =
  let w = x.len
  var xFlip = x
  var yFlip = y
  xFlip[w - 1] = aigNot(x[w - 1])
  yFlip[w - 1] = aigNot(y[w - 1])
  b.ultBits(xFlip, yFlip)

type
  BlastedFormula* = object
    aig*: AigBuilder
    cnf*: CnfProblem
    varBitSatIds*: seq[seq[int32]]
    rootAig*: uint32
    aigGatesCount*: uint64

proc bitBlastToCnf*(dag: BvDag, root: int32): BlastedFormula =
  var aig = initAig()
  var varBitAigs = newSeq[seq[uint32]](dag.varWidths.len)
  var nodeBits = newSeq[seq[uint32]](dag.nodes.len)
  var computed = newSeq[bool](dag.nodes.len)

  # Pre-allocate AIG inputs for all DAG variables in deterministic order
  for vid in 0 ..< dag.varWidths.len:
    let w = dag.varWidths[vid]
    var bits = newSeq[uint32](w)
    for k in 0 ..< w:
      bits[k] = aig.aigInput()
    varBitAigs[vid] = bits

  var stack = @[root]
  while stack.len > 0:
    let id = stack[^1]
    if computed[id]:
      discard stack.pop()
      continue
    let n = dag.nodes[id]
    var ready = true
    case n.op
    of opConst, opVar: discard
    of opNot, opNeg, opExtract:
      if not computed[n.a]:
        stack.add(n.a)
        ready = false
    of opIte:
      if not computed[n.a]:
        stack.add(n.a); ready = false
      if not computed[n.b]:
        stack.add(n.b); ready = false
      if not computed[n.c]:
        stack.add(n.c); ready = false
    else:
      if not computed[n.a]:
        stack.add(n.a); ready = false
      if not computed[n.b]:
        stack.add(n.b); ready = false
    if not ready:
      continue
    discard stack.pop()

    case n.op
    of opConst:
      nodeBits[id] = constBits(n.val, n.width)
    of opVar:
      nodeBits[id] = varBitAigs[n.a]
    of opNot:
      let a = nodeBits[n.a]
      var r = newSeq[uint32](a.len)
      for i in 0 ..< a.len: r[i] = aigNot(a[i])
      nodeBits[id] = r
    of opNeg:
      nodeBits[id] = aig.negBits(nodeBits[n.a])
    of opAnd:
      let a = nodeBits[n.a]; let b = nodeBits[n.b]
      var r = newSeq[uint32](a.len)
      for i in 0 ..< a.len: r[i] = aig.aigAnd(a[i], b[i])
      nodeBits[id] = r
    of opOr:
      let a = nodeBits[n.a]; let b = nodeBits[n.b]
      var r = newSeq[uint32](a.len)
      for i in 0 ..< a.len: r[i] = aig.aigOr(a[i], b[i])
      nodeBits[id] = r
    of opXor:
      let a = nodeBits[n.a]; let b = nodeBits[n.b]
      var r = newSeq[uint32](a.len)
      for i in 0 ..< a.len: r[i] = aig.aigXor(a[i], b[i])
      nodeBits[id] = r
    of opAdd:
      nodeBits[id] = aig.addBits(nodeBits[n.a], nodeBits[n.b])
    of opSub:
      nodeBits[id] = aig.subBits(nodeBits[n.a], nodeBits[n.b])
    of opMul:
      nodeBits[id] = aig.mulBits(nodeBits[n.a], nodeBits[n.b])
    of opShl:
      nodeBits[id] = aig.barrelShift(nodeBits[n.a], nodeBits[n.b], 0)
    of opLshr:
      nodeBits[id] = aig.barrelShift(nodeBits[n.a], nodeBits[n.b], 1)
    of opAshr:
      nodeBits[id] = aig.barrelShift(nodeBits[n.a], nodeBits[n.b], 2)
    of opConcat:
      let hi = nodeBits[n.a]
      let lo = nodeBits[n.b]
      var r = newSeq[uint32](hi.len + lo.len)
      for i in 0 ..< lo.len: r[i] = lo[i]
      for i in 0 ..< hi.len: r[lo.len + i] = hi[i]
      nodeBits[id] = r
    of opExtract:
      let a = nodeBits[n.a]
      var r = newSeq[uint32](n.width)
      for i in 0 ..< n.width:
        r[i] = a[n.c + i]
      nodeBits[id] = r
    of opEq:
      nodeBits[id] = @[aig.eqBits(nodeBits[n.a], nodeBits[n.b])]
    of opUlt:
      nodeBits[id] = @[aig.ultBits(nodeBits[n.a], nodeBits[n.b])]
    of opSlt:
      nodeBits[id] = @[aig.sltBits(nodeBits[n.a], nodeBits[n.b])]
    of opIte:
      let c = nodeBits[n.a][0]
      let t = nodeBits[n.b]
      let f = nodeBits[n.c]
      var r = newSeq[uint32](t.len)
      for i in 0 ..< t.len:
        r[i] = aig.aigIte(c, t[i], f[i])
      nodeBits[id] = r
    computed[id] = true

  let rootAig = nodeBits[root][0]

  # Tseitin encoding: map reachable AIG nodes to SAT variables (1-based)
  var nodeToVar = newSeq[int32](aig.nodes.len)
  var nextSatVar: int32 = 1

  var varBitSatIds = newSeq[seq[int32]](varBitAigs.len)
  for vid in 0 ..< varBitAigs.len:
    let bits = varBitAigs[vid]
    var sbits = newSeq[int32](bits.len)
    for k in 0 ..< bits.len:
      let nid = bits[k] shr 1
      if nodeToVar[nid] == 0:
        nodeToVar[nid] = nextSatVar
        nextSatVar += 1
      sbits[k] = nodeToVar[nid]
    varBitSatIds[vid] = sbits

  proc aigLitToSat(l: uint32, nodeToVar: var seq[int32], nextSatVar: var int32): int32 =
    let nid = l shr 1
    let inv = (l and 1'u32) != 0
    if nid == 0:
      return 0 # handled by caller
    if nodeToVar[nid] == 0:
      nodeToVar[nid] = nextSatVar
      nextSatVar += 1
    let v = nodeToVar[nid]
    if inv: -v else: v

  var clauses: seq[seq[int32]] = @[]
  var visited = newSeq[bool](aig.nodes.len)
  var astack: seq[uint32] = @[]
  var gateCount = 0'u64
  if (rootAig shr 1) != 0:
    astack.add(rootAig shr 1)

  while astack.len > 0:
    let nid = astack.pop()
    if nid == 0 or visited[nid]: continue
    visited[nid] = true
    let node = aig.nodes[nid]
    if node.isInput: continue
    gateCount += 1

    let g = aigLitToSat(nid shl 1, nodeToVar, nextSatVar)
    let a = aigLitToSat(node.lhs, nodeToVar, nextSatVar)
    let b = aigLitToSat(node.rhs, nodeToVar, nextSatVar)
    # g <=> (a & b)
    clauses.add(@[-g, a])
    clauses.add(@[-g, b])
    clauses.add(@[g, -a, -b])

    if (node.lhs shr 1) != 0: astack.add(node.lhs shr 1)
    if (node.rhs shr 1) != 0: astack.add(node.rhs shr 1)

  # Assert rootAig == true
  if rootAig == AIG_FALSE:
    clauses.add(@[]) # empty conflict clause => immediate UNSAT
  elif rootAig != AIG_TRUE:
    let rSat = aigLitToSat(rootAig, nodeToVar, nextSatVar)
    clauses.add(@[rSat])

  BlastedFormula(
    aig: aig,
    cnf: CnfProblem(numVars: nextSatVar - 1, clauses: clauses),
    varBitSatIds: varBitSatIds,
    rootAig: rootAig,
    aigGatesCount: gateCount,
  )

{.pop.}
