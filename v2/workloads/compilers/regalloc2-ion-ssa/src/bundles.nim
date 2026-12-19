import ssa_ir, liveness

const
  MAX_BUNDLES* = 512

type
  LocKind* = enum
    locUnassigned
    locPReg
    locSpill

  PhysLoc* = object
    kind*: LocKind
    index*: int16

  LiveBundle* = object
    id*: int16
    firstRange*: int16
    rangeCount*: int16
    spillCost*: uint32
    totalSpan*: int32
    fixedReg*: int8
    hasFixed*: bool
    evictCount*: uint8
    splitDone*: bool
    loc*: PhysLoc

  BundleStore* = object
    bundles*: array[MAX_BUNDLES, LiveBundle]
    numBundles*: int16
    nextRangeInBundle*: array[MAX_RANGES, int16]
    heap*: array[MAX_BUNDLES, int16]
    heapLen*: int16

proc rangesOverlap*(aStart, aEnd, bStart, bEnd: int32): bool =
  return (aStart < bEnd) and (bStart < aEnd)

proc bundleOverlapsRange*(bs: BundleStore, lv: LivenessInfo, bId: int16, s, e: int32): bool =
  var cur = bs.bundles[bId].firstRange
  while cur >= 0:
    let r = lv.ranges[cur]
    if rangesOverlap(r.startPt, r.endPt, s, e):
      return true
    cur = bs.nextRangeInBundle[cur]
  return false

proc bundlesConflict*(bs: BundleStore, lv: LivenessInfo, bA, bB: int16): bool =
  var curA = bs.bundles[bA].firstRange
  while curA >= 0:
    let rA = lv.ranges[curA]
    if bundleOverlapsRange(bs, lv, bB, rA.startPt, rA.endPt):
      return true
    curA = bs.nextRangeInBundle[curA]
  return false

proc recomputeBundleMetrics*(bs: var BundleStore, lv: LivenessInfo, bId: int16) =
  var cost = 0'u32
  var span = 0'i32
  var cur = bs.bundles[bId].firstRange
  var hasFix = false
  var fixR = -1'i8
  while cur >= 0:
    let r = lv.ranges[cur]
    cost += r.weight
    span += (r.endPt - r.startPt)
    if r.hasFixed and not hasFix:
      hasFix = true
      fixR = r.fixedPref
    cur = bs.nextRangeInBundle[cur]
  if span < 1: span = 1
  bs.bundles[bId].totalSpan = span
  bs.bundles[bId].spillCost = (cost * 100'u32) div uint32(span)
  if bs.bundles[bId].spillCost == 0:
    bs.bundles[bId].spillCost = 1
  bs.bundles[bId].hasFixed = hasFix
  bs.bundles[bId].fixedReg = fixR

proc bundlePriorityGreater(bs: BundleStore, a, b: int16): bool =
  let ba = bs.bundles[a]
  let bb = bs.bundles[b]
  if ba.hasFixed != bb.hasFixed:
    return ba.hasFixed
  if ba.spillCost != bb.spillCost:
    return ba.spillCost > bb.spillCost
  return ba.totalSpan > bb.totalSpan

proc heapPush*(bs: var BundleStore, bId: int16) =
  var idx = bs.heapLen
  bs.heap[idx] = bId
  bs.heapLen += 1
  while idx > 0:
    let par = (idx - 1) shr 1
    if bundlePriorityGreater(bs, bs.heap[idx], bs.heap[par]):
      let tmp = bs.heap[idx]
      bs.heap[idx] = bs.heap[par]
      bs.heap[par] = tmp
      idx = par
    else:
      break

proc heapPop*(bs: var BundleStore): int16 =
  result = bs.heap[0]
  bs.heapLen -= 1
  if bs.heapLen > 0:
    bs.heap[0] = bs.heap[bs.heapLen]
    var idx = 0'i16
    while true:
      let l = idx * 2 + 1
      let r = l + 1
      var best = idx
      if l < bs.heapLen and bundlePriorityGreater(bs, bs.heap[l], bs.heap[best]):
        best = l
      if r < bs.heapLen and bundlePriorityGreater(bs, bs.heap[r], bs.heap[best]):
        best = r
      if best == idx:
        break
      let tmp = bs.heap[idx]
      bs.heap[idx] = bs.heap[best]
      bs.heap[best] = tmp
      idx = best

proc mergeBundles*(bs: var BundleStore, lv: var LivenessInfo, keepId, dropId: int16) =
  if keepId == dropId: return
  if bs.bundles[keepId].hasFixed and bs.bundles[dropId].hasFixed and
     bs.bundles[keepId].fixedReg != bs.bundles[dropId].fixedReg:
    return
  if bundlesConflict(bs, lv, keepId, dropId):
    return
  var tail = bs.bundles[keepId].firstRange
  while bs.nextRangeInBundle[tail] >= 0:
    tail = bs.nextRangeInBundle[tail]
  bs.nextRangeInBundle[tail] = bs.bundles[dropId].firstRange
  bs.bundles[keepId].rangeCount += bs.bundles[dropId].rangeCount
  var cur = bs.bundles[dropId].firstRange
  while cur >= 0:
    lv.ranges[cur].bundleId = keepId
    cur = bs.nextRangeInBundle[cur]
  bs.bundles[dropId].firstRange = -1
  bs.bundles[dropId].rangeCount = 0
  recomputeBundleMetrics(bs, lv, keepId)

proc buildAndCoalesceBundles*(fn: SsaFunc, lv: var LivenessInfo, bs: var BundleStore) =
  bs.numBundles = 0
  bs.heapLen = 0
  for i in 0..<MAX_RANGES:
    bs.nextRangeInBundle[i] = -1

  var vregToRange: array[MAX_VREGS, int16]
  for v in 0..<MAX_VREGS:
    vregToRange[v] = -1

  for i in 0..<int(lv.numRanges):
    let rId = int16(i)
    let bId = bs.numBundles
    bs.numBundles += 1
    bs.bundles[bId] = LiveBundle(
      id: bId,
      firstRange: rId,
      rangeCount: 1,
      evictCount: 0,
      splitDone: false,
      loc: PhysLoc(kind: locUnassigned, index: -1)
    )
    lv.ranges[rId].bundleId = bId
    vregToRange[lv.ranges[rId].vreg] = rId
    recomputeBundleMetrics(bs, lv, bId)

  # Coalesce across 2-address ReuseDef constraints and block-parameter edge copies
  for iIdx in 0..<int(fn.numInsts):
    let ins = fn.insts[iIdx]
    if ins.hasDef and ins.defConstraint.kind == ckReuseDef:
      let rDef = vregToRange[ins.defVreg]
      let rSrc = vregToRange[ins.uses[ins.defConstraint.reuseIdx]]
      if rDef >= 0 and rSrc >= 0:
        mergeBundles(bs, lv, lv.ranges[rDef].bundleId, lv.ranges[rSrc].bundleId)

    if ins.op == opJump:
      let tgt = ins.target0
      for p in 0..<int(ins.numBranchArgs0):
        let rParam = vregToRange[fn.blocks[tgt].params[p]]
        let rArg = vregToRange[ins.branchArgs0[p]]
        if rParam >= 0 and rArg >= 0:
          mergeBundles(bs, lv, lv.ranges[rParam].bundleId, lv.ranges[rArg].bundleId)
    elif ins.op == opBranch:
      let t0 = ins.target0
      for p in 0..<int(ins.numBranchArgs0):
        let rParam = vregToRange[fn.blocks[t0].params[p]]
        let rArg = vregToRange[ins.branchArgs0[p]]
        if rParam >= 0 and rArg >= 0:
          mergeBundles(bs, lv, lv.ranges[rParam].bundleId, lv.ranges[rArg].bundleId)
      let t1 = ins.target1
      for p in 0..<int(ins.numBranchArgs1):
        let rParam = vregToRange[fn.blocks[t1].params[p]]
        let rArg = vregToRange[ins.branchArgs1[p]]
        if rParam >= 0 and rArg >= 0:
          mergeBundles(bs, lv, lv.ranges[rParam].bundleId, lv.ranges[rArg].bundleId)

  for b in 0..<int(bs.numBundles):
    if bs.bundles[b].rangeCount > 0:
      heapPush(bs, int16(b))
