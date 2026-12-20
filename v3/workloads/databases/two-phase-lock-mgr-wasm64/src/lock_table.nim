{.push checks: off.}

import wfg

const
  MAX_RESOURCES* = 512
  LOCK_HASH_SZ* = 1024
  MAX_GRANTS* = 2048
  MAX_WAITS* = 1024
  INVALID_IDX* = -1'i32

type
  LockMode* = enum
    lmNone = 0
    lmIS = 1
    lmIX = 2
    lmS = 3
    lmSIX = 4
    lmX = 5

  AcquireStatus* = enum
    asGranted = 0
    asWaiting = 1
    asFull = 2

  GrantNode* = object
    txId*: int32
    mode*: LockMode
    next*: int32

  WaitNode* = object
    txId*: int32
    mode*: LockMode
    isUpgrade*: bool
    next*: int32

  LockBucket* = object
    resId*: uint64
    occupied*: bool
    groupMode*: LockMode
    grantHead*: int32
    waitHead*: int32
    waitTail*: int32

  LockManager* = object
    buckets*: array[LOCK_HASH_SZ, LockBucket]
    grants*: array[MAX_GRANTS, GrantNode]
    grantFree*: array[MAX_GRANTS, int32]
    grantFreeTop*: int32
    waits*: array[MAX_WAITS, WaitNode]
    waitFree*: array[MAX_WAITS, int32]
    waitFreeTop*: int32

    wfg*: WaitForGraph
    totalGrants*: uint64
    totalUpgrades*: uint64
    totalWaits*: uint64
    totalDeadlocks*: uint64
    totalReleases*: uint64

# Gray et al. (1975) Multiple Granularity Lock Compatibility Matrix
# Rows: held mode (None, IS, IX, S, SIX, X), Cols: requested mode
const COMPAT_MATRIX: array[6, array[6, bool]] = [
  # None: compatible with everything
  [true, true, true, true, true, true],
  # IS: compatible with IS, IX, S, SIX
  [true, true, true, true, true, false],
  # IX: compatible with IS, IX
  [true, true, true, false, false, false],
  # S: compatible with IS, S
  [true, true, false, true, false, false],
  # SIX: compatible with IS
  [true, true, false, false, false, false],
  # X: compatible with nothing
  [true, false, false, false, false, false]
]

# Lattice supremum (join) of two lock modes
const MODE_JOIN: array[6, array[6, LockMode]] = [
  [lmNone, lmIS,  lmIX,  lmS,   lmSIX, lmX],
  [lmIS,   lmIS,  lmIX,  lmS,   lmSIX, lmX],
  [lmIX,   lmIX,  lmIX,  lmSIX, lmSIX, lmX],
  [lmS,    lmS,   lmSIX, lmS,   lmSIX, lmX],
  [lmSIX,  lmSIX, lmSIX, lmSIX, lmSIX, lmX],
  [lmX,    lmX,   lmX,   lmX,   lmX,   lmX]
]

proc isCompatible*(held, req: LockMode): bool {.inline.} =
  COMPAT_MATRIX[ord(held)][ord(req)]

proc strengthenMode*(a, b: LockMode): LockMode {.inline.} =
  MODE_JOIN[ord(a)][ord(b)]

proc initLockManager*(lm: var LockManager) =
  for i in 0 ..< LOCK_HASH_SZ:
    lm.buckets[i].occupied = false
    lm.buckets[i].resId = 0'u64
    lm.buckets[i].groupMode = lmNone
    lm.buckets[i].grantHead = INVALID_IDX
    lm.buckets[i].waitHead = INVALID_IDX
    lm.buckets[i].waitTail = INVALID_IDX
  for i in 0 ..< MAX_GRANTS:
    lm.grantFree[i] = int32(MAX_GRANTS - 1 - i)
  lm.grantFreeTop = int32(MAX_GRANTS)
  for i in 0 ..< MAX_WAITS:
    lm.waitFree[i] = int32(MAX_WAITS - 1 - i)
  lm.waitFreeTop = int32(MAX_WAITS)
  initWfg(lm.wfg)
  lm.totalGrants = 0'u64
  lm.totalUpgrades = 0'u64
  lm.totalWaits = 0'u64
  lm.totalDeadlocks = 0'u64
  lm.totalReleases = 0'u64

proc allocGrant(lm: var LockManager): int32 {.inline.} =
  if lm.grantFreeTop <= 0'i32: return INVALID_IDX
  lm.grantFreeTop -= 1'i32
  lm.grantFree[lm.grantFreeTop]

proc freeGrant(lm: var LockManager, idx: int32) {.inline.} =
  if idx != INVALID_IDX and lm.grantFreeTop < int32(MAX_GRANTS):
    lm.grantFree[lm.grantFreeTop] = idx
    lm.grantFreeTop += 1'i32

proc allocWait(lm: var LockManager): int32 {.inline.} =
  if lm.waitFreeTop <= 0'i32: return INVALID_IDX
  lm.waitFreeTop -= 1'i32
  lm.waitFree[lm.waitFreeTop]

proc freeWait(lm: var LockManager, idx: int32) {.inline.} =
  if idx != INVALID_IDX and lm.waitFreeTop < int32(MAX_WAITS):
    lm.waitFree[lm.waitFreeTop] = idx
    lm.waitFreeTop += 1'i32

proc hashRes(resId: uint64): int32 {.inline.} =
  var x = resId xor (resId shr 30)
  x *= 0xbf58476d1ce4e5b9'u64
  x = x xor (x shr 27)
  int32(x and uint64(LOCK_HASH_SZ - 1))

proc findOrInsertBucket(lm: var LockManager, resId: uint64): int32 =
  var slot = hashRes(resId)
  var steps = 0'i32
  while steps < int32(LOCK_HASH_SZ):
    if not lm.buckets[slot].occupied:
      lm.buckets[slot].occupied = true
      lm.buckets[slot].resId = resId
      lm.buckets[slot].groupMode = lmNone
      lm.buckets[slot].grantHead = INVALID_IDX
      lm.buckets[slot].waitHead = INVALID_IDX
      lm.buckets[slot].waitTail = INVALID_IDX
      return slot
    if lm.buckets[slot].resId == resId:
      return slot
    slot = (slot + 1'i32) and int32(LOCK_HASH_SZ - 1)
    steps += 1'i32
  INVALID_IDX

proc recomputeGroupMode(lm: var LockManager, bIdx: int32) =
  var gm = lmNone
  var cur = lm.buckets[bIdx].grantHead
  while cur != INVALID_IDX:
    gm = strengthenMode(gm, lm.grants[cur].mode)
    cur = lm.grants[cur].next
  lm.buckets[bIdx].groupMode = gm

proc compatibleWithOtherHolders(lm: LockManager, bIdx: int32, txId: int32, reqMode: LockMode): bool =
  var cur = lm.buckets[bIdx].grantHead
  while cur != INVALID_IDX:
    if lm.grants[cur].txId != txId:
      if not isCompatible(lm.grants[cur].mode, reqMode):
        return false
    cur = lm.grants[cur].next
  true

proc appendWaiter(lm: var LockManager, bIdx: int32, txId: int32, mode: LockMode, isUpgrade: bool): bool =
  # Avoid duplicating same waiter
  var cur = lm.buckets[bIdx].waitHead
  while cur != INVALID_IDX:
    if lm.waits[cur].txId == txId:
      lm.waits[cur].mode = strengthenMode(lm.waits[cur].mode, mode)
      lm.waits[cur].isUpgrade = lm.waits[cur].isUpgrade or isUpgrade
      return true
    cur = lm.waits[cur].next

  let wn = allocWait(lm)
  if wn == INVALID_IDX:
    return false
  lm.waits[wn] = WaitNode(txId: txId, mode: mode, isUpgrade: isUpgrade, next: INVALID_IDX)
  if isUpgrade:
    # Upgrades get priority at the front of the wait queue to prevent starvation
    lm.waits[wn].next = lm.buckets[bIdx].waitHead
    lm.buckets[bIdx].waitHead = wn
    if lm.buckets[bIdx].waitTail == INVALID_IDX:
      lm.buckets[bIdx].waitTail = wn
  else:
    if lm.buckets[bIdx].waitTail == INVALID_IDX:
      lm.buckets[bIdx].waitHead = wn
      lm.buckets[bIdx].waitTail = wn
    else:
      lm.waits[lm.buckets[bIdx].waitTail].next = wn
      lm.buckets[bIdx].waitTail = wn
  lm.totalWaits += 1'u64
  true

proc acquireLock*(lm: var LockManager, txId: int32, resId: uint64, reqMode: LockMode): AcquireStatus =
  let bIdx = findOrInsertBucket(lm, resId)
  if bIdx == INVALID_IDX:
    return asFull

  # Check if txId already holds a lock on this resource
  var cur = lm.buckets[bIdx].grantHead
  while cur != INVALID_IDX:
    if lm.grants[cur].txId == txId:
      let joined = strengthenMode(lm.grants[cur].mode, reqMode)
      if joined == lm.grants[cur].mode:
        return asGranted
      # Lock upgrade requested
      if compatibleWithOtherHolders(lm, bIdx, txId, joined):
        lm.grants[cur].mode = joined
        recomputeGroupMode(lm, bIdx)
        lm.totalUpgrades += 1'u64
        return asGranted
      else:
        if not appendWaiter(lm, bIdx, txId, joined, true):
          return asFull
        return asWaiting
    cur = lm.grants[cur].next

  # New lock request: grant if no waiters ahead and compatible with groupMode
  if lm.buckets[bIdx].waitHead == INVALID_IDX and isCompatible(lm.buckets[bIdx].groupMode, reqMode):
    let gn = allocGrant(lm)
    if gn == INVALID_IDX:
      return asFull
    lm.grants[gn] = GrantNode(txId: txId, mode: reqMode, next: lm.buckets[bIdx].grantHead)
    lm.buckets[bIdx].grantHead = gn
    lm.buckets[bIdx].groupMode = strengthenMode(lm.buckets[bIdx].groupMode, reqMode)
    lm.wfg.heldCount[txId] += 1'u16
    lm.totalGrants += 1'u64
    return asGranted

  if not appendWaiter(lm, bIdx, txId, reqMode, false):
    return asFull
  asWaiting

proc drainWaitQueue(lm: var LockManager, bIdx: int32, unblocked: var array[MAX_TXS, bool]) =
  while lm.buckets[bIdx].waitHead != INVALID_IDX:
    let wIdx = lm.buckets[bIdx].waitHead
    let wTx = lm.waits[wIdx].txId
    let wMode = lm.waits[wIdx].mode
    let wUp = lm.waits[wIdx].isUpgrade

    if not compatibleWithOtherHolders(lm, bIdx, wTx, wMode):
      break # FIFO fairness: stop at first blocked waiter

    # Pop from wait queue
    lm.buckets[bIdx].waitHead = lm.waits[wIdx].next
    if lm.buckets[bIdx].waitHead == INVALID_IDX:
      lm.buckets[bIdx].waitTail = INVALID_IDX
    freeWait(lm, wIdx)

    if wUp:
      var gCur = lm.buckets[bIdx].grantHead
      while gCur != INVALID_IDX:
        if lm.grants[gCur].txId == wTx:
          lm.grants[gCur].mode = strengthenMode(lm.grants[gCur].mode, wMode)
          lm.totalUpgrades += 1'u64
          break
        gCur = lm.grants[gCur].next
      recomputeGroupMode(lm, bIdx)
    else:
      let gn = allocGrant(lm)
      if gn != INVALID_IDX:
        lm.grants[gn] = GrantNode(txId: wTx, mode: wMode, next: lm.buckets[bIdx].grantHead)
        lm.buckets[bIdx].grantHead = gn
        lm.buckets[bIdx].groupMode = strengthenMode(lm.buckets[bIdx].groupMode, wMode)
        lm.wfg.heldCount[wTx] += 1'u16
        lm.totalGrants += 1'u64
    unblocked[wTx] = true

# Strict 2PL: release ALL locks held or waited on by txId (only at commit or abort)
proc releaseAllForTx*(lm: var LockManager, txId: int32, unblocked: var array[MAX_TXS, bool]) =
  for bIdx in 0'i32 ..< int32(LOCK_HASH_SZ):
    if not lm.buckets[bIdx].occupied:
      continue
    var touched = false

    # Remove any grants held by txId
    var prevG = INVALID_IDX
    var curG = lm.buckets[bIdx].grantHead
    while curG != INVALID_IDX:
      let nxtG = lm.grants[curG].next
      if lm.grants[curG].txId == txId:
        if prevG == INVALID_IDX:
          lm.buckets[bIdx].grantHead = nxtG
        else:
          lm.grants[prevG].next = nxtG
        freeGrant(lm, curG)
        if lm.wfg.heldCount[txId] > 0'u16:
          lm.wfg.heldCount[txId] -= 1'u16
        lm.totalReleases += 1'u64
        touched = true
      else:
        prevG = curG
      curG = nxtG

    # Remove any wait queue entries for txId
    var prevW = INVALID_IDX
    var curW = lm.buckets[bIdx].waitHead
    while curW != INVALID_IDX:
      let nxtW = lm.waits[curW].next
      if lm.waits[curW].txId == txId:
        if prevW == INVALID_IDX:
          lm.buckets[bIdx].waitHead = nxtW
        else:
          lm.waits[prevW].next = nxtW
        if lm.buckets[bIdx].waitTail == curW:
          lm.buckets[bIdx].waitTail = prevW
        freeWait(lm, curW)
        touched = true
      else:
        prevW = curW
      curW = nxtW

    if touched:
      recomputeGroupMode(lm, bIdx)
      drainWaitQueue(lm, bIdx, unblocked)

# Rebuild Wait-For Graph edges from current lock table wait queues and holders
proc rebuildWaitForGraph*(lm: var LockManager) =
  clearEdges(lm.wfg)
  for bIdx in 0'i32 ..< int32(LOCK_HASH_SZ):
    if not lm.buckets[bIdx].occupied or lm.buckets[bIdx].waitHead == INVALID_IDX:
      continue
    var wCur = lm.buckets[bIdx].waitHead
    while wCur != INVALID_IDX:
      let waiter = lm.waits[wCur].txId
      let wMode = lm.waits[wCur].mode
      # Waiter waits on every incompatible holder
      var gCur = lm.buckets[bIdx].grantHead
      while gCur != INVALID_IDX:
        let holder = lm.grants[gCur].txId
        if holder != waiter and not isCompatible(lm.grants[gCur].mode, wMode):
          addWaitEdge(lm.wfg, waiter, holder)
        gCur = lm.grants[gCur].next
      # Also waits on earlier incompatible waiters in FIFO queue
      var pCur = lm.buckets[bIdx].waitHead
      while pCur != wCur:
        let earlier = lm.waits[pCur].txId
        if earlier != waiter and not isCompatible(lm.waits[pCur].mode, wMode):
          addWaitEdge(lm.wfg, waiter, earlier)
        pCur = lm.waits[pCur].next
      wCur = lm.waits[wCur].next
