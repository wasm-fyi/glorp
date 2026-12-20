import ssa_ir, liveness, bundles

const
  MAX_SPLIT_MOVES* = 256
  MAX_SPILL_SLOTS* = 64

type
  SplitMove* = object
    pt*: int32
    vreg*: int16
    fromLoc*: PhysLoc
    toLoc*: PhysLoc

  IonAllocResult* = object
    numSpillSlots*: int16
    evictions*: uint32
    splits*: uint32
    spills*: uint32
    splitMoves*: array[MAX_SPLIT_MOVES, SplitMove]
    numSplitMoves*: int16
    # Map PReg -> list of allocated LiveBundle IDs
    pregBundles*: array[MAX_PREGS, array[64, int16]]
    pregBundleCount*: array[MAX_PREGS, int16]
    spillBundles*: array[MAX_SPILL_SLOTS, array[64, int16]]
    spillBundleCount*: array[MAX_SPILL_SLOTS, int16]

proc bundleHitsClobber(bs: BundleStore, lv: LivenessInfo, bId: int16, preg: int8): bool =
  if preg >= MAX_CALLER_SAVED:
    return false
  for c in 0..<int(lv.numClobbers):
    let cpt = lv.clobberPts[c]
    if bundleOverlapsRange(bs, lv, bId, cpt, cpt + 1):
      return true
  return false

proc removeBundleFromPReg(res: var IonAllocResult, preg: int8, bId: int16) =
  let n = int(res.pregBundleCount[preg])
  for i in 0..<n:
    if res.pregBundles[preg][i] == bId:
      res.pregBundles[preg][i] = res.pregBundles[preg][n - 1]
      res.pregBundleCount[preg] -= 1
      return

proc tryAssignPReg(fn: SsaFunc, lv: LivenessInfo, bs: var BundleStore,
                   res: var IonAllocResult, bId: int16, p: int8): bool =
  if bundleHitsClobber(bs, lv, bId, p):
    return false
  for i in 0..<int(res.pregBundleCount[p]):
    let other = res.pregBundles[p][i]
    if bundlesConflict(bs, lv, bId, other):
      return false
  let cnt = res.pregBundleCount[p]
  if cnt >= 64: return false
  res.pregBundles[p][cnt] = bId
  res.pregBundleCount[p] = cnt + 1
  bs.bundles[bId].loc = PhysLoc(kind: locPReg, index: int16(p))
  return true

proc assignSpillSlot(lv: LivenessInfo, bs: var BundleStore,
                     res: var IonAllocResult, bId: int16) =
  for s in 0..<int(res.numSpillSlots):
    var ok = true
    for i in 0..<int(res.spillBundleCount[s]):
      if bundlesConflict(bs, lv, bId, res.spillBundles[s][i]):
        ok = false
        break
    if ok and res.spillBundleCount[s] < 64:
      res.spillBundles[s][res.spillBundleCount[s]] = bId
      res.spillBundleCount[s] += 1
      bs.bundles[bId].loc = PhysLoc(kind: locSpill, index: int16(s))
      res.spills += 1
      return
  let s = res.numSpillSlots
  if s < MAX_SPILL_SLOTS:
    res.numSpillSlots += 1
    res.spillBundles[s][0] = bId
    res.spillBundleCount[s] = 1
    bs.bundles[bId].loc = PhysLoc(kind: locSpill, index: s)
    res.spills += 1

proc trySplitBundle(fn: SsaFunc, lv: var LivenessInfo, bs: var BundleStore,
                    res: var IonAllocResult, bId: int16): bool =
  if bs.bundles[bId].splitDone or bs.bundles[bId].rangeCount != 1:
    return false
  let rId = bs.bundles[bId].firstRange
  let r = lv.ranges[rId]
  let span = r.endPt - r.startPt
  if span < 6 or lv.numRanges >= MAX_RANGES - 1 or bs.numBundles >= MAX_BUNDLES - 1:
    return false

  # Find the block containing r.startPt so any split point inside that block dominates r2
  var startBlk = -1
  for b in 0..<int(fn.numBlocks):
    if r.startPt >= lv.blockStartPt[b] and r.startPt < lv.blockEndPt[b]:
      startBlk = b
      break
  if startBlk < 0:
    return false

  let blkTermEarly = lv.blockEndPt[startBlk] - 3
  var splitPt = -1'i32
  # If a clobber is inside startBlk after r.startPt, split just before the clobber
  for c in 0..<int(lv.numClobbers):
    let cpt = lv.clobberPts[c]
    if cpt > r.startPt + 2 and cpt - 1 <= blkTermEarly and cpt < r.endPt:
      splitPt = cpt - 1
      break
  # Otherwise, if r spans beyond startBlk, split at startBlk's terminator earlyPt
  if splitPt < 0 and r.endPt > lv.blockEndPt[startBlk] and blkTermEarly > r.startPt + 1:
    splitPt = blkTermEarly
  # Otherwise intra-block midpoint split
  if splitPt < 0 and r.endPt <= lv.blockEndPt[startBlk]:
    splitPt = r.startPt + ((span div 2) div 3) * 3

  if splitPt <= r.startPt + 1 or splitPt >= r.endPt - 1:
    return false

  # Split range r into [r.startPt, splitPt) and [splitPt, r.endPt)
  let r2Id = lv.numRanges
  lv.numRanges += 1
  lv.ranges[r2Id] = LiveRange(
    vreg: r.vreg,
    startPt: splitPt,
    endPt: r.endPt,
    bundleId: -1,
    weight: max(1'u32, r.weight div 2),
    fixedPref: -1,
    hasFixed: false
  )
  lv.ranges[rId].endPt = splitPt
  lv.ranges[rId].weight = max(1'u32, r.weight - lv.ranges[r2Id].weight)

  bs.bundles[bId].splitDone = true
  recomputeBundleMetrics(bs, lv, bId)

  let b2Id = bs.numBundles
  bs.numBundles += 1
  bs.bundles[b2Id] = LiveBundle(
    id: b2Id,
    firstRange: r2Id,
    rangeCount: 1,
    evictCount: 0,
    splitDone: true,
    loc: PhysLoc(kind: locUnassigned, index: -1)
  )
  lv.ranges[r2Id].bundleId = b2Id
  recomputeBundleMetrics(bs, lv, b2Id)

  heapPush(bs, bId)
  heapPush(bs, b2Id)
  res.splits += 1
  return true

proc runIonAllocator*(fn: SsaFunc, lv: var LivenessInfo, bs: var BundleStore, res: var IonAllocResult) =
  res.numSpillSlots = 0
  res.evictions = 0
  res.splits = 0
  res.spills = 0
  res.numSplitMoves = 0
  for p in 0..<MAX_PREGS:
    res.pregBundleCount[p] = 0
  for s in 0..<MAX_SPILL_SLOTS:
    res.spillBundleCount[s] = 0

  var iter = 0
  while bs.heapLen > 0 and iter < 2048:
    iter += 1
    let bId = heapPop(bs)
    if bs.bundles[bId].rangeCount == 0:
      continue

    var assigned = false
    if bs.bundles[bId].hasFixed:
      let pref = bs.bundles[bId].fixedReg
      if pref >= 0 and pref < fn.numPRegs:
        assigned = tryAssignPReg(fn, lv, bs, res, bId, pref)

    if not assigned:
      # Prefer callee-saved PRegs first when bundle crosses a call clobber
      for p in countdown(int(fn.numPRegs) - 1, 0):
        if tryAssignPReg(fn, lv, bs, res, bId, int8(p)):
          assigned = true
          break

    if assigned:
      continue

    # Try backtracking eviction of lower-cost conflicting bundles
    if bs.bundles[bId].evictCount < 3:
      var bestP = -1'i8
      var bestCost = 0xFFFFFFFF'u32
      for p in 0..<int(fn.numPRegs):
        if bundleHitsClobber(bs, lv, bId, int8(p)):
          continue
        var sumCost = 0'u32
        var maxConfCost = 0'u32
        var confCount = 0
        for i in 0..<int(res.pregBundleCount[p]):
          let other = res.pregBundles[p][i]
          if bundlesConflict(bs, lv, bId, other):
            confCount += 1
            let oc = bs.bundles[other].spillCost
            sumCost += oc
            if oc > maxConfCost: maxConfCost = oc
        if confCount > 0 and maxConfCost < bs.bundles[bId].spillCost and sumCost < bestCost:
          bestCost = sumCost
          bestP = int8(p)

      if bestP >= 0:
        var toEvict: array[64, int16]
        var evCnt = 0
        for i in 0..<int(res.pregBundleCount[bestP]):
          let other = res.pregBundles[bestP][i]
          if bundlesConflict(bs, lv, bId, other):
            toEvict[evCnt] = other
            evCnt += 1
        for k in 0..<evCnt:
          let ob = toEvict[k]
          removeBundleFromPReg(res, bestP, ob)
          bs.bundles[ob].loc = PhysLoc(kind: locUnassigned, index: -1)
          bs.bundles[ob].evictCount += 1
          heapPush(bs, ob)
          res.evictions += 1
        discard tryAssignPReg(fn, lv, bs, res, bId, bestP)
        continue

    # Try splitting bundle across clobber or block exit
    if trySplitBundle(fn, lv, bs, res, bId):
      continue

    # Spill to colored SpillSlot
    assignSpillSlot(lv, bs, res, bId)

  # Collect split moves wherever a VReg has adjacent split ranges with different PhysLocs
  for i in 0..<int(lv.numRanges):
    let rA = lv.ranges[i]
    for j in 0..<int(lv.numRanges):
      if i == j: continue
      let rB = lv.ranges[j]
      if rA.vreg == rB.vreg and rA.endPt == rB.startPt:
        let locA = bs.bundles[rA.bundleId].loc
        let locB = bs.bundles[rB.bundleId].loc
        if locA != locB and res.numSplitMoves < MAX_SPLIT_MOVES:
          res.splitMoves[res.numSplitMoves] = SplitMove(
            pt: rB.startPt, vreg: rA.vreg, fromLoc: locA, toLoc: locB
          )
          res.numSplitMoves += 1

proc lookupVregLoc*(lv: LivenessInfo, bs: BundleStore, vreg: int16, pt: int32): PhysLoc =
  for i in 0..<int(lv.numRanges):
    let r = lv.ranges[i]
    if r.vreg == vreg and pt >= r.startPt and pt < r.endPt:
      return bs.bundles[r.bundleId].loc
  return PhysLoc(kind: locUnassigned, index: -1)
