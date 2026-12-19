{.push checks: off.}

import bv_dag

type
  RewriteStats* = object
    rulesFired*: uint64
    nodesBefore*: uint64
    nodesAfter*: uint64
    substitutions*: uint64
    constantFolded*: uint64

proc isConst(dag: BvDag, id: int32, outVal: var uint64): bool {.inline.} =
  let n = dag.nodes[id]
  if n.op == opConst:
    outVal = n.val
    return true
  false

proc isPow2(v: uint64, shift: var int32): bool {.inline.} =
  if v == 0 or (v and (v - 1)) != 0:
    return false
  var x = v
  var s: int32 = 0
  while (x and 1'u64) == 0:
    x = x shr 1
    s += 1
  shift = s
  true

proc rewriteStep(dag: var BvDag, id: int32, memo: var seq[int32], stats: var RewriteStats): int32 =
  if memo[id] >= 0:
    return memo[id]

  let n = dag.nodes[id]
  let w = n.width
  let mask = widthMask(w)
  var res: int32 = id

  case n.op
  of opConst, opVar:
    res = id
  of opNot:
    let a = rewriteStep(dag, n.a, memo, stats)
    var ca: uint64
    if isConst(dag, a, ca):
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, not ca)
    elif dag.nodes[a].op == opNot:
      stats.rulesFired += 1
      res = dag.nodes[a].a
    else:
      res = dag.mkUnary(opNot, a)
  of opNeg:
    let a = rewriteStep(dag, n.a, memo, stats)
    var ca: uint64
    if isConst(dag, a, ca):
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, 0'u64 - ca)
    elif dag.nodes[a].op == opNeg:
      stats.rulesFired += 1
      res = dag.nodes[a].a
    else:
      res = dag.mkUnary(opNeg, a)
  of opAnd:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    if a > b: swap(a, b)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca and cb)
    elif (aC and ca == 0) or (bC and cb == 0):
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif aC and ca == mask:
      stats.rulesFired += 1
      res = b
    elif bC and cb == mask:
      stats.rulesFired += 1
      res = a
    elif a == b:
      stats.rulesFired += 1
      res = a
    elif (dag.nodes[a].op == opNot and dag.nodes[a].a == b) or (dag.nodes[b].op == opNot and dag.nodes[b].a == a):
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    else:
      res = dag.mkBin(opAnd, a, b)
  of opOr:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    if a > b: swap(a, b)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca or cb)
    elif (aC and ca == mask) or (bC and cb == mask):
      stats.rulesFired += 1
      res = dag.mkConst(w, mask)
    elif aC and ca == 0:
      stats.rulesFired += 1
      res = b
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif a == b:
      stats.rulesFired += 1
      res = a
    elif (dag.nodes[a].op == opNot and dag.nodes[a].a == b) or (dag.nodes[b].op == opNot and dag.nodes[b].a == a):
      stats.rulesFired += 1
      res = dag.mkConst(w, mask)
    else:
      res = dag.mkBin(opOr, a, b)
  of opXor:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    if a > b: swap(a, b)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca xor cb)
    elif aC and ca == 0:
      stats.rulesFired += 1
      res = b
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif aC and ca == mask:
      stats.rulesFired += 1
      res = dag.mkUnary(opNot, b)
    elif bC and cb == mask:
      stats.rulesFired += 1
      res = dag.mkUnary(opNot, a)
    elif a == b:
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif (dag.nodes[a].op == opNot and dag.nodes[a].a == b) or (dag.nodes[b].op == opNot and dag.nodes[b].a == a):
      stats.rulesFired += 1
      res = dag.mkConst(w, mask)
    elif dag.nodes[a].op == opXor and isConst(dag, dag.nodes[a].b, ca) and bC:
      stats.rulesFired += 1
      let cNew = dag.mkConst(w, ca xor cb)
      res = dag.mkBin(opXor, dag.nodes[a].a, cNew)
    else:
      res = dag.mkBin(opXor, a, b)
  of opAdd:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    # Canonical: constants on right
    var ca, cb: uint64
    if isConst(dag, a, ca) and not isConst(dag, b, cb):
      swap(a, b)
    elif not isConst(dag, a, ca) and not isConst(dag, b, cb) and a > b:
      swap(a, b)
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca + cb)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif (dag.nodes[a].op == opNeg and dag.nodes[a].a == b) or (dag.nodes[b].op == opNeg and dag.nodes[b].a == a):
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif a == b and w > 1:
      stats.rulesFired += 1
      let one = dag.mkConst(w, 1)
      res = dag.mkBin(opShl, a, one)
    elif dag.nodes[a].op == opAdd and isConst(dag, dag.nodes[a].b, ca) and bC:
      stats.rulesFired += 1
      let cSum = dag.mkConst(w, ca + cb)
      res = dag.mkBin(opAdd, dag.nodes[a].a, cSum)
    else:
      res = dag.mkBin(opAdd, a, b)
  of opSub:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca - cb)
    elif a == b:
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif bC:
      stats.rulesFired += 1
      let negB = dag.mkConst(w, 0'u64 - cb)
      res = dag.mkBin(opAdd, a, negB)
    elif aC and ca == 0:
      stats.rulesFired += 1
      res = dag.mkUnary(opNeg, b)
    else:
      res = dag.mkBin(opSub, a, b)
  of opMul:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    if isConst(dag, a, ca) and not isConst(dag, b, cb):
      swap(a, b)
    elif not isConst(dag, a, ca) and not isConst(dag, b, cb) and a > b:
      swap(a, b)
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    var sh: int32
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, ca * cb)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif bC and cb == 1:
      stats.rulesFired += 1
      res = a
    elif bC and cb == mask:
      stats.rulesFired += 1
      res = dag.mkUnary(opNeg, a)
    elif bC and isPow2(cb, sh):
      stats.rulesFired += 1
      let shNode = dag.mkConst(w, uint64(sh))
      res = dag.mkBin(opShl, a, shNode)
    elif dag.nodes[a].op == opMul and isConst(dag, dag.nodes[a].b, ca) and bC:
      stats.rulesFired += 1
      let cProd = dag.mkConst(w, ca * cb)
      res = dag.mkBin(opMul, dag.nodes[a].a, cProd)
    else:
      res = dag.mkBin(opMul, a, b)
  of opShl:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, if cb >= uint64(w): 0'u64 else: ca shl cb)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif bC and cb >= uint64(w):
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif aC and ca == 0:
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    else:
      res = dag.mkBin(opShl, a, b)
  of opLshr:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, if cb >= uint64(w): 0'u64 else: ca shr cb)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    elif bC and cb >= uint64(w):
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    elif aC and ca == 0:
      stats.rulesFired += 1
      res = dag.mkConst(w, 0)
    else:
      res = dag.mkBin(opLshr, a, b)
  of opAshr:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      let sx = cast[int64](signExtend(ca, w))
      let v = if cb >= uint64(w): (if sx < 0: mask else: 0'u64) else: cast[uint64](sx shr cb)
      res = dag.mkConst(w, v)
    elif bC and cb == 0:
      stats.rulesFired += 1
      res = a
    else:
      res = dag.mkBin(opAshr, a, b)
  of opConcat:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    if isConst(dag, a, ca) and isConst(dag, b, cb):
      stats.rulesFired += 1
      stats.constantFolded += 1
      let loW = dag.nodes[b].width
      res = dag.mkConst(w, (ca shl loW) or cb)
    else:
      res = dag.mkConcat(a, b)
  of opExtract:
    let a = rewriteStep(dag, n.a, memo, stats)
    let hi = n.b
    let lo = n.c
    var ca: uint64
    if isConst(dag, a, ca):
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(w, (ca shr lo) and mask)
    elif lo == 0 and hi == dag.nodes[a].width - 1:
      stats.rulesFired += 1
      res = a
    elif dag.nodes[a].op == opConcat:
      let hiChild = dag.nodes[a].a
      let loChild = dag.nodes[a].b
      let loW = dag.nodes[loChild].width
      if hi < loW:
        stats.rulesFired += 1
        res = dag.mkExtract(loChild, hi, lo)
      elif lo >= loW:
        stats.rulesFired += 1
        res = dag.mkExtract(hiChild, hi - loW, lo - loW)
      else:
        res = dag.mkExtract(a, hi, lo)
    else:
      res = dag.mkExtract(a, hi, lo)
  of opEq:
    var a = rewriteStep(dag, n.a, memo, stats)
    var b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    if isConst(dag, a, ca) and not isConst(dag, b, cb):
      swap(a, b)
    elif not isConst(dag, a, ca) and not isConst(dag, b, cb) and a > b:
      swap(a, b)
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if a == b:
      stats.rulesFired += 1
      res = dag.mkConst(1, 1)
    elif aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(1, if ca == cb: 1'u64 else: 0'u64)
    elif dag.nodes[a].op == opAdd and isConst(dag, dag.nodes[a].b, ca) and bC:
      # (x + ca) == cb  ==>  x == (cb - ca)
      stats.rulesFired += 1
      let ww = dag.nodes[a].width
      let rhs = dag.mkConst(ww, cb - ca)
      res = dag.mkBin(opEq, dag.nodes[a].a, rhs)
    elif dag.nodes[a].op == opXor and isConst(dag, dag.nodes[a].b, ca) and bC:
      stats.rulesFired += 1
      let ww = dag.nodes[a].width
      let rhs = dag.mkConst(ww, cb xor ca)
      res = dag.mkBin(opEq, dag.nodes[a].a, rhs)
    elif dag.nodes[a].op == opAnd and isConst(dag, dag.nodes[a].b, ca) and bC and (cb and not ca) != 0:
      # (x & ca) == cb where cb has bits outside ca => false!
      stats.rulesFired += 1
      res = dag.mkConst(1, 0)
    elif dag.nodes[a].op == opShl and isConst(dag, dag.nodes[a].b, ca) and bC and ca > 0:
      let lowMask = if ca >= 64: 0xFFFFFFFFFFFFFFFF'u64 else: (1'u64 shl ca) - 1'u64
      if (cb and lowMask) != 0:
        stats.rulesFired += 1
        res = dag.mkConst(1, 0)
      else:
        res = dag.mkBin(opEq, a, b)
    else:
      res = dag.mkBin(opEq, a, b)
  of opUlt:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    let aC = isConst(dag, a, ca)
    let bC = isConst(dag, b, cb)
    if a == b or (bC and cb == 0):
      stats.rulesFired += 1
      res = dag.mkConst(1, 0)
    elif aC and bC:
      stats.rulesFired += 1
      stats.constantFolded += 1
      res = dag.mkConst(1, if ca < cb: 1'u64 else: 0'u64)
    else:
      res = dag.mkBin(opUlt, a, b)
  of opSlt:
    let a = rewriteStep(dag, n.a, memo, stats)
    let b = rewriteStep(dag, n.b, memo, stats)
    var ca, cb: uint64
    if a == b:
      stats.rulesFired += 1
      res = dag.mkConst(1, 0)
    elif isConst(dag, a, ca) and isConst(dag, b, cb):
      stats.rulesFired += 1
      stats.constantFolded += 1
      let ww = dag.nodes[a].width
      let sa = cast[int64](signExtend(ca, ww))
      let sb = cast[int64](signExtend(cb, ww))
      res = dag.mkConst(1, if sa < sb: 1'u64 else: 0'u64)
    else:
      res = dag.mkBin(opSlt, a, b)
  of opIte:
    let cond = rewriteStep(dag, n.a, memo, stats)
    let tBr = rewriteStep(dag, n.b, memo, stats)
    let fBr = rewriteStep(dag, n.c, memo, stats)
    var cc: uint64
    if isConst(dag, cond, cc):
      stats.rulesFired += 1
      res = if (cc and 1'u64) != 0: tBr else: fBr
    elif tBr == fBr:
      stats.rulesFired += 1
      res = tBr
    else:
      res = dag.mkIte(cond, tBr, fBr)

  if res >= memo.len:
    let oldLen = memo.len
    memo.setLen(dag.nodes.len)
    for k in oldLen ..< memo.len:
      memo[k] = -1
  memo[id] = res
  res

proc substVars(dag: var BvDag, id: int32, varMap: seq[int32], memo: var seq[int32]): int32 =
  if memo[id] >= 0:
    return memo[id]
  let n = dag.nodes[id]
  var res: int32
  case n.op
  of opConst:
    res = id
  of opVar:
    if n.a < int32(varMap.len) and varMap[n.a] >= 0:
      res = varMap[n.a]
    else:
      res = id
  of opNot, opNeg:
    let a = substVars(dag, n.a, varMap, memo)
    res = dag.mkUnary(n.op, a)
  of opExtract:
    let a = substVars(dag, n.a, varMap, memo)
    res = dag.mkExtract(a, n.b, n.c)
  of opConcat:
    let a = substVars(dag, n.a, varMap, memo)
    let b = substVars(dag, n.b, varMap, memo)
    res = dag.mkConcat(a, b)
  of opIte:
    let a = substVars(dag, n.a, varMap, memo)
    let b = substVars(dag, n.b, varMap, memo)
    let c = substVars(dag, n.c, varMap, memo)
    res = dag.mkIte(a, b, c)
  else:
    let a = substVars(dag, n.a, varMap, memo)
    let b = substVars(dag, n.b, varMap, memo)
    res = dag.mkBin(n.op, a, b)

  if res >= memo.len:
    let oldLen = memo.len
    memo.setLen(dag.nodes.len)
    for k in oldLen ..< memo.len:
      memo[k] = -1
  memo[id] = res
  res

proc collectTopAnds(dag: BvDag, id: int32, outList: var seq[int32]) =
  let n = dag.nodes[id]
  if n.op == opAnd and n.width == 1:
    collectTopAnds(dag, n.a, outList)
    collectTopAnds(dag, n.b, outList)
  else:
    outList.add(id)

proc countReachable(dag: BvDag, root: int32): uint64 =
  var seen = newSeq[bool](dag.nodes.len)
  var stack = @[root]
  var cnt = 0'u64
  while stack.len > 0:
    let id = stack.pop()
    if seen[id]: continue
    seen[id] = true
    cnt += 1
    let n = dag.nodes[id]
    case n.op
    of opConst, opVar: discard
    of opNot, opNeg, opExtract: stack.add(n.a)
    of opIte:
      stack.add(n.a)
      stack.add(n.b)
      stack.add(n.c)
    else:
      stack.add(n.a)
      stack.add(n.b)
  cnt

proc rewriteAndNormalize*(dag: var BvDag, rootIn: int32, forcedVars: var seq[uint64], forcedMask: var seq[bool]): tuple[root: int32, stats: RewriteStats] =
  var stats: RewriteStats
  stats.nodesBefore = countReachable(dag, rootIn)
  var cur = rootIn
  var varMap = newSeq[int32](dag.varWidths.len)
  for i in 0 ..< varMap.len:
    varMap[i] = -1

  for pass in 0 ..< 6:
    var memo = newSeq[int32](dag.nodes.len)
    for i in 0 ..< memo.len: memo[i] = -1
    let nextRoot = rewriteStep(dag, cur, memo, stats)

    # Extract top-level unit equalities (var == const) and substitute across DAG
    var conjuncts: seq[int32] = @[]
    collectTopAnds(dag, nextRoot, conjuncts)
    var didSubst = false
    for cId in conjuncts:
      let cn = dag.nodes[cId]
      if cn.op == opEq:
        let lhs = dag.nodes[cn.a]
        let rhs = dag.nodes[cn.b]
        if lhs.op == opVar and rhs.op == opConst:
          if varMap[lhs.a] < 0:
            varMap[lhs.a] = cn.b
            forcedVars[lhs.a] = rhs.val
            forcedMask[lhs.a] = true
            stats.substitutions += 1
            didSubst = true

    if didSubst:
      var smemo = newSeq[int32](dag.nodes.len)
      for i in 0 ..< smemo.len: smemo[i] = -1
      cur = substVars(dag, nextRoot, varMap, smemo)
    elif nextRoot == cur:
      break
    else:
      cur = nextRoot

  stats.nodesAfter = countReachable(dag, cur)
  (cur, stats)

{.pop.}
