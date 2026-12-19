import ssa_ir, liveness, bundles, ion_alloc

const
  MAX_RESOLVED_MOVES* = 32
  MAX_EDGES* = 48

type
  MoveOp* = object
    kind*: uint8 # 0 = copy (dst <- src), 1 = swap (a <-> b)
    dst*: PhysLoc
    src*: PhysLoc

  EdgeMoveList* = object
    pred*: int16
    succ*: int16
    count*: int16
    moves*: array[MAX_RESOLVED_MOVES, MoveOp]

  MoveSchedule* = object
    edges*: array[MAX_EDGES, EdgeMoveList]
    numEdges*: int16
    splitPts*: array[64, int32]
    splitLists*: array[64, EdgeMoveList]
    numSplitPts*: int16

# Multi-value parallel move resolution:
# Takes parallel assignments (dst[k] <- src[k]) and lowers them into an ordered
# sequence of copies and cycle-breaking swaps without clobbering live inputs.
proc resolveParallelMoves*(dsts: openArray[PhysLoc], srcs: openArray[PhysLoc],
                           outList: var EdgeMoveList) =
  var n = dsts.len
  var dArr: array[16, PhysLoc]
  var sArr: array[16, PhysLoc]
  var rem = 0
  for i in 0..<n:
    if dsts[i] != srcs[i] and dsts[i].kind != locUnassigned and srcs[i].kind != locUnassigned:
      dArr[rem] = dsts[i]
      sArr[rem] = srcs[i]
      rem += 1

  outList.count = 0
  var guard = 0
  while rem > 0 and guard < 64:
    guard += 1
    # Find an acyclic move whose dst is not used as src by any other remaining move
    var acyclicIdx = -1
    for i in 0..<rem:
      var usedAsSrc = false
      for j in 0..<rem:
        if i != j and sArr[j] == dArr[i]:
          usedAsSrc = true
          break
      if not usedAsSrc:
        acyclicIdx = i
        break

    if acyclicIdx >= 0:
      if outList.count < MAX_RESOLVED_MOVES:
        outList.moves[outList.count] = MoveOp(kind: 0, dst: dArr[acyclicIdx], src: sArr[acyclicIdx])
        outList.count += 1
      dArr[acyclicIdx] = dArr[rem - 1]
      sArr[acyclicIdx] = sArr[rem - 1]
      rem -= 1
    else:
      # Break cycle by swapping (dArr[0] <-> sArr[0]) and rewriting any remaining src == dArr[0] to sArr[0]
      let a = dArr[0]
      let b = sArr[0]
      if outList.count < MAX_RESOLVED_MOVES:
        outList.moves[outList.count] = MoveOp(kind: 1, dst: a, src: b)
        outList.count += 1
      # After swap(a, b): old value of a is now in b, old value of b is now in a (so move 0 is satisfied!)
      dArr[0] = dArr[rem - 1]
      sArr[0] = sArr[rem - 1]
      rem -= 1
      for j in 0..<rem:
        if sArr[j] == a:
          sArr[j] = b

proc buildEdgeMoves*(fn: SsaFunc, lv: LivenessInfo, bs: BundleStore,
                     res: IonAllocResult, sched: var MoveSchedule) =
  sched.numEdges = 0
  sched.numSplitPts = 0

  # Resolve parallel split moves grouped by program point
  var i = 0
  var usedPts: array[64, int32]
  var numUsed = 0
  while i < int(res.numSplitMoves):
    let pt = res.splitMoves[i].pt
    var seen = false
    for u in 0..<numUsed:
      if usedPts[u] == pt:
        seen = true
        break
    if not seen and numUsed < 64 and sched.numSplitPts < 64:
      usedPts[numUsed] = pt
      numUsed += 1
      var dsts: array[16, PhysLoc]
      var srcs: array[16, PhysLoc]
      var cnt = 0
      for j in 0..<int(res.numSplitMoves):
        if res.splitMoves[j].pt == pt and cnt < 16:
          dsts[cnt] = res.splitMoves[j].toLoc
          srcs[cnt] = res.splitMoves[j].fromLoc
          cnt += 1
      var sl: EdgeMoveList
      resolveParallelMoves(dsts.toOpenArray(0, cnt - 1), srcs.toOpenArray(0, cnt - 1), sl)
      sched.splitPts[sched.numSplitPts] = pt
      sched.splitLists[sched.numSplitPts] = sl
      sched.numSplitPts += 1
    i += 1
  for b in 0..<int(fn.numBlocks):
    let blk = fn.blocks[b]
    if blk.instEnd <= blk.instStart: continue
    let termIdx = blk.instEnd - 1
    let term = fn.insts[termIdx]
    let termPt = int32(termIdx) * 3

    if term.op == opJump and term.numBranchArgs0 > 0 and sched.numEdges < MAX_EDGES:
      let tgt = term.target0
      var dsts: array[MAX_EDGE_ARGS, PhysLoc]
      var srcs: array[MAX_EDGE_ARGS, PhysLoc]
      let cnt = int(term.numBranchArgs0)
      let tgtPt = lv.blockStartPt[tgt]
      for k in 0..<cnt:
        dsts[k] = lookupVregLoc(lv, bs, fn.blocks[tgt].params[k], tgtPt)
        srcs[k] = lookupVregLoc(lv, bs, term.branchArgs0[k], termPt)
      var el: EdgeMoveList
      el.pred = int16(b)
      el.succ = tgt
      resolveParallelMoves(dsts.toOpenArray(0, cnt - 1), srcs.toOpenArray(0, cnt - 1), el)
      sched.edges[sched.numEdges] = el
      sched.numEdges += 1
    elif term.op == opBranch:
      if term.numBranchArgs0 > 0 and sched.numEdges < MAX_EDGES:
        let tgt = term.target0
        var dsts: array[MAX_EDGE_ARGS, PhysLoc]
        var srcs: array[MAX_EDGE_ARGS, PhysLoc]
        let cnt = int(term.numBranchArgs0)
        let tgtPt = lv.blockStartPt[tgt]
        for k in 0..<cnt:
          dsts[k] = lookupVregLoc(lv, bs, fn.blocks[tgt].params[k], tgtPt)
          srcs[k] = lookupVregLoc(lv, bs, term.branchArgs0[k], termPt)
        var el: EdgeMoveList
        el.pred = int16(b)
        el.succ = tgt
        resolveParallelMoves(dsts.toOpenArray(0, cnt - 1), srcs.toOpenArray(0, cnt - 1), el)
        sched.edges[sched.numEdges] = el
        sched.numEdges += 1
      if term.numBranchArgs1 > 0 and sched.numEdges < MAX_EDGES:
        let tgt = term.target1
        var dsts: array[MAX_EDGE_ARGS, PhysLoc]
        var srcs: array[MAX_EDGE_ARGS, PhysLoc]
        let cnt = int(term.numBranchArgs1)
        let tgtPt = lv.blockStartPt[tgt]
        for k in 0..<cnt:
          dsts[k] = lookupVregLoc(lv, bs, fn.blocks[tgt].params[k], tgtPt)
          srcs[k] = lookupVregLoc(lv, bs, term.branchArgs1[k], termPt)
        var el: EdgeMoveList
        el.pred = int16(b)
        el.succ = tgt
        resolveParallelMoves(dsts.toOpenArray(0, cnt - 1), srcs.toOpenArray(0, cnt - 1), el)
        sched.edges[sched.numEdges] = el
        sched.numEdges += 1
