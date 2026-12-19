{.push checks: off.}

type
  BvOp* = enum
    opConst
    opVar
    opNot
    opNeg
    opAnd
    opOr
    opXor
    opAdd
    opSub
    opMul
    opShl
    opLshr
    opAshr
    opConcat
    opExtract
    opEq
    opUlt
    opSlt
    opIte

  BvNode* = object
    op*: BvOp
    width*: int32
    a*: int32      # child 0 or varId
    b*: int32      # child 1 or hi
    c*: int32      # child 2 (for Ite) or lo (for Extract)
    val*: uint64   # constant value (for opConst)

  BvDag* = object
    nodes*: seq[BvNode]
    buckets*: seq[int32]   # open-addressing hash-consing table storing nodeIdx + 1
    varWidths*: seq[int32]

proc widthMask*(w: int32): uint64 {.inline.} =
  if w >= 64:
    0xFFFFFFFFFFFFFFFF'u64
  elif w <= 0:
    0'u64
  else:
    (1'u64 shl w) - 1'u64

proc signExtend*(v: uint64, w: int32): uint64 {.inline.} =
  let m = widthMask(w)
  let x = v and m
  if w <= 0 or w >= 64:
    return x
  let signBit = 1'u64 shl (w - 1)
  if (x and signBit) != 0:
    x or (not m)
  else:
    x

proc initBvDag*(hashPow2: int = 4096): BvDag =
  result.nodes = newSeqOfCap[BvNode](512)
  result.buckets = newSeq[int32](hashPow2)
  result.varWidths = @[]

proc hashNode(n: BvNode): uint64 {.inline.} =
  var h = uint64(ord(n.op)) * 0x9E3779B97F4A7C15'u64
  h = (h xor uint64(n.width)) * 0xBF58476D1CE4E5B9'u64
  h = (h xor uint64(n.a)) * 0x94D049BB133111EB'u64
  h = (h xor uint64(n.b)) * 0x9E3779B97F4A7C15'u64
  h = (h xor uint64(n.c)) * 0xBF58476D1CE4E5B9'u64
  h = h xor n.val
  h xor (h shr 31)

proc rehash(dag: var BvDag) =
  let newCap = dag.buckets.len * 2
  dag.buckets = newSeq[int32](newCap)
  let mask = newCap - 1
  for i in 0 ..< dag.nodes.len:
    var idx = int(hashNode(dag.nodes[i]) and uint64(mask))
    while dag.buckets[idx] != 0:
      idx = (idx + 1) and mask
    dag.buckets[idx] = int32(i + 1)

proc intern*(dag: var BvDag, nodeIn: BvNode): int32 =
  var n = nodeIn
  if n.op == opConst:
    n.val = n.val and widthMask(n.width)
  if (dag.nodes.len + 1) * 2 >= dag.buckets.len:
    dag.rehash()
  let mask = dag.buckets.len - 1
  var idx = int(hashNode(n) and uint64(mask))
  while dag.buckets[idx] != 0:
    let existing = dag.buckets[idx] - 1
    let e = dag.nodes[existing]
    if e.op == n.op and e.width == n.width and e.a == n.a and e.b == n.b and e.c == n.c and e.val == n.val:
      return existing
    idx = (idx + 1) and mask
  let id = int32(dag.nodes.len)
  dag.nodes.add(n)
  dag.buckets[idx] = id + 1
  id

proc mkConst*(dag: var BvDag, width: int32, val: uint64): int32 =
  dag.intern(BvNode(op: opConst, width: width, val: val and widthMask(width)))

proc mkVar*(dag: var BvDag, width: int32): int32 =
  let vid = int32(dag.varWidths.len)
  dag.varWidths.add(width)
  dag.intern(BvNode(op: opVar, width: width, a: vid))

proc mkVarWithId*(dag: var BvDag, width, vid: int32): int32 =
  while dag.varWidths.len <= int(vid):
    dag.varWidths.add(width)
  dag.intern(BvNode(op: opVar, width: width, a: vid))

proc mkUnary*(dag: var BvDag, op: BvOp, x: int32): int32 =
  let w = dag.nodes[x].width
  dag.intern(BvNode(op: op, width: w, a: x))

proc mkBin*(dag: var BvDag, op: BvOp, x, y: int32): int32 =
  let w =
    if op in {opEq, opUlt, opSlt}: 1'i32
    else: dag.nodes[x].width
  dag.intern(BvNode(op: op, width: w, a: x, b: y))

proc mkConcat*(dag: var BvDag, hi, lo: int32): int32 =
  let w = dag.nodes[hi].width + dag.nodes[lo].width
  dag.intern(BvNode(op: opConcat, width: w, a: hi, b: lo))

proc mkExtract*(dag: var BvDag, x, hi, lo: int32): int32 =
  let w = hi - lo + 1
  dag.intern(BvNode(op: opExtract, width: w, a: x, b: hi, c: lo))

proc mkIte*(dag: var BvDag, cond, tBr, fBr: int32): int32 =
  let w = dag.nodes[tBr].width
  dag.intern(BvNode(op: opIte, width: w, a: cond, b: tBr, c: fBr))

proc evalNode*(dag: BvDag, root: int32, env: seq[uint64]): uint64 =
  var vals = newSeq[uint64](dag.nodes.len)
  var computed = newSeq[bool](dag.nodes.len)
  var stack = @[root]
  while stack.len > 0:
    let id = stack[^1]
    if computed[id]:
      discard stack.pop()
      continue
    let n = dag.nodes[id]
    var ready = true
    case n.op
    of opConst, opVar:
      discard
    of opNot, opNeg, opExtract:
      if not computed[n.a]:
        stack.add(n.a)
        ready = false
    of opAnd, opOr, opXor, opAdd, opSub, opMul, opShl, opLshr, opAshr, opConcat, opEq, opUlt, opSlt:
      if not computed[n.a]:
        stack.add(n.a)
        ready = false
      if not computed[n.b]:
        stack.add(n.b)
        ready = false
    of opIte:
      if not computed[n.a]:
        stack.add(n.a)
        ready = false
      if not computed[n.b]:
        stack.add(n.b)
        ready = false
      if not computed[n.c]:
        stack.add(n.c)
        ready = false
    if not ready:
      continue
    discard stack.pop()
    let m = widthMask(n.width)
    case n.op
    of opConst:
      vals[id] = n.val and m
    of opVar:
      vals[id] = env[n.a] and m
    of opNot:
      vals[id] = (not vals[n.a]) and m
    of opNeg:
      vals[id] = (0'u64 - vals[n.a]) and m
    of opAnd:
      vals[id] = (vals[n.a] and vals[n.b]) and m
    of opOr:
      vals[id] = (vals[n.a] or vals[n.b]) and m
    of opXor:
      vals[id] = (vals[n.a] xor vals[n.b]) and m
    of opAdd:
      vals[id] = (vals[n.a] + vals[n.b]) and m
    of opSub:
      vals[id] = (vals[n.a] - vals[n.b]) and m
    of opMul:
      vals[id] = (vals[n.a] * vals[n.b]) and m
    of opShl:
      let sh = vals[n.b]
      vals[id] = if sh >= uint64(n.width): 0'u64 else: (vals[n.a] shl sh) and m
    of opLshr:
      let sh = vals[n.b]
      vals[id] = if sh >= uint64(n.width): 0'u64 else: (vals[n.a] shr sh) and m
    of opAshr:
      let sh = vals[n.b]
      let sx = cast[int64](signExtend(vals[n.a], n.width))
      if sh >= uint64(n.width):
        vals[id] = if sx < 0: m else: 0'u64
      else:
        vals[id] = cast[uint64](sx shr sh) and m
    of opConcat:
      let loW = dag.nodes[n.b].width
      vals[id] = ((vals[n.a] shl loW) or vals[n.b]) and m
    of opExtract:
      vals[id] = (vals[n.a] shr n.c) and m
    of opEq:
      vals[id] = if vals[n.a] == vals[n.b]: 1'u64 else: 0'u64
    of opUlt:
      vals[id] = if vals[n.a] < vals[n.b]: 1'u64 else: 0'u64
    of opSlt:
      let w = dag.nodes[n.a].width
      let sa = cast[int64](signExtend(vals[n.a], w))
      let sb = cast[int64](signExtend(vals[n.b], w))
      vals[id] = if sa < sb: 1'u64 else: 0'u64
    of opIte:
      vals[id] = if (vals[n.a] and 1'u64) != 0: vals[n.b] else: vals[n.c]
    computed[id] = true
  vals[root]

{.pop.}
