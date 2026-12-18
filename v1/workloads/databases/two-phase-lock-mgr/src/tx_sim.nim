{.push checks: off.}

import wfg, lock_table

type
  TxStatus* = enum
    tsFree = 0
    tsRunning = 1
    tsBlocked = 2
    tsCommitted = 3
    tsAborted = 4

  LockOp* = object
    resId*: uint64
    mode*: LockMode

  SimTx* = object
    id*: int32
    status*: TxStatus
    ops*: array[8, LockOp]
    opCount*: int32
    nextOp*: int32
    retries*: uint16

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc makeResId*(granularity: uint64, tbl, page, row: uint64): uint64 {.inline.} =
  (granularity shl 48) or ((tbl and 0xFFFF'u64) shl 32) or ((page and 0xFFFF'u64) shl 16) or (row and 0xFFFF'u64)

proc resolveDeadlocks(
  lm: var LockManager,
  txs: var array[MAX_TXS, SimTx],
  txCount: int32,
  unblocked: var array[MAX_TXS, bool]
) =
  while true:
    rebuildWaitForGraph(lm)
    let victim = detectDeadlockCycle(lm.wfg)
    if victim < 0'i32 or victim >= txCount:
      break
    lm.totalDeadlocks += 1'u64
    for i in 0 ..< MAX_TXS:
      unblocked[i] = false
    releaseAllForTx(lm, victim, unblocked)
    lm.wfg.active[victim] = false
    txs[victim].status = tsAborted
    txs[victim].nextOp = 0'i32
    txs[victim].retries += 1'u16
    for i in 0'i32 ..< txCount:
      if unblocked[i] and txs[i].status == tsBlocked:
        txs[i].status = tsRunning
        txs[i].nextOp += 1'i32

proc runSchedule*(lm: var LockManager, txs: var array[MAX_TXS, SimTx], txCount: int32): uint64 =
  var unblocked: array[MAX_TXS, bool]
  var orderCounter = 1'u32
  for i in 0'i32 ..< txCount:
    lm.wfg.active[i] = true
    lm.wfg.heldCount[i] = 0'u16
    lm.wfg.startOrder[i] = orderCounter
    orderCounter += 1'u32

  var committed = 0'i32
  var ticks = 0'i32
  while committed < txCount and ticks < 4096'i32:
    ticks += 1'i32
    var progressed = false
    for i in 0'i32 ..< txCount:
      if txs[i].status == tsAborted:
        # Restart aborted victim at end of queue with fresh startOrder
        txs[i].status = tsRunning
        txs[i].nextOp = 0'i32
        lm.wfg.active[i] = true
        lm.wfg.startOrder[i] = orderCounter
        orderCounter += 1'u32
      if txs[i].status != tsRunning:
        continue

      progressed = true
      if txs[i].nextOp >= txs[i].opCount:
        # Commit: Strict 2PL releases all held locks atomically at commit
        for k in 0 ..< MAX_TXS: unblocked[k] = false
        releaseAllForTx(lm, i, unblocked)
        lm.wfg.active[i] = false
        txs[i].status = tsCommitted
        committed += 1'i32
        for k in 0'i32 ..< txCount:
          if unblocked[k] and txs[k].status == tsBlocked:
            txs[k].status = tsRunning
            txs[k].nextOp += 1'i32
      else:
        let op = txs[i].ops[txs[i].nextOp]
        let st = acquireLock(lm, i, op.resId, op.mode)
        if st == asGranted:
          txs[i].nextOp += 1'i32
        elif st == asWaiting:
          txs[i].status = tsBlocked
          resolveDeadlocks(lm, txs, txCount, unblocked)
        else:
          return 0xDEAD0001'u64

    if not progressed:
      resolveDeadlocks(lm, txs, txCount, unblocked)

  if committed != txCount:
    return 0xDEAD0002'u64

  # Verify zero leaked locks at end of epoch
  for i in 0'i32 ..< txCount:
    if lm.wfg.heldCount[i] != 0'u16:
      return 0xDEAD0003'u64

  uint64(ticks)

proc runAllWorkloads*(lm: var LockManager): uint64 =
  var txs: array[MAX_TXS, SimTx]
  var h = 14695981039346656037'u64

  # Phase 1: Classic 2-tx AB/BA cycles + 4-tx ring cycle with intention locks & S->X upgrades
  for i in 0 ..< 6:
    txs[i] = SimTx(id: int32(i), status: tsRunning, opCount: 0, nextOp: 0, retries: 0)
  let tbl0 = makeResId(1, 0, 0, 0)
  let rowA = makeResId(3, 0, 1, 10)
  let rowB = makeResId(3, 0, 1, 11)
  let rowC = makeResId(3, 0, 1, 12)
  let rowD = makeResId(3, 0, 1, 13)

  # 4-tx cycle: T0 locks A->B, T1 locks B->C, T2 locks C->D, T3 locks D->A (plus IX on tbl0)
  txs[0].ops[0] = LockOp(resId: tbl0, mode: lmIX)
  txs[0].ops[1] = LockOp(resId: rowA, mode: lmS)
  txs[0].ops[2] = LockOp(resId: rowA, mode: lmX) # upgrade S->X
  txs[0].ops[3] = LockOp(resId: rowB, mode: lmX)
  txs[0].opCount = 4

  txs[1].ops[0] = LockOp(resId: tbl0, mode: lmIX)
  txs[1].ops[1] = LockOp(resId: rowB, mode: lmX)
  txs[1].ops[2] = LockOp(resId: rowC, mode: lmX)
  txs[1].opCount = 3

  txs[2].ops[0] = LockOp(resId: tbl0, mode: lmIX)
  txs[2].ops[1] = LockOp(resId: rowC, mode: lmX)
  txs[2].ops[2] = LockOp(resId: rowD, mode: lmX)
  txs[2].opCount = 3

  txs[3].ops[0] = LockOp(resId: tbl0, mode: lmIX)
  txs[3].ops[1] = LockOp(resId: rowD, mode: lmX)
  txs[3].ops[2] = LockOp(resId: rowA, mode: lmX)
  txs[3].opCount = 3

  # Concurrent reader T4 (IS on tbl0, S on rowA) & T5 (SIX on tbl0, X on rowB)
  txs[4].ops[0] = LockOp(resId: tbl0, mode: lmIS)
  txs[4].ops[1] = LockOp(resId: rowA, mode: lmS)
  txs[4].opCount = 2

  txs[5].ops[0] = LockOp(resId: tbl0, mode: lmSIX)
  txs[5].ops[1] = LockOp(resId: rowB, mode: lmX)
  txs[5].opCount = 2

  let ticks1 = runSchedule(lm, txs, 6)
  if ticks1 >= 0xDEAD0000'u64:
    return ticks1
  h = (h xor ticks1) * 1099511628211'u64

  # Phase 2: 16 high-contention hierarchical OLTP epochs (24 concurrent txs each)
  var rng = 0x3250_4C5F_4D47_5231'u64
  for epoch in 0 ..< 16:
    let nTx = 24'i32
    for t in 0'i32 ..< nTx:
      txs[t] = SimTx(id: t, status: tsRunning, opCount: 0, nextOp: 0, retries: 0)
      let r1 = splitmix64(rng)
      let tbl = r1 and 3'u64
      let pg = (r1 shr 4) and 3'u64
      let row1 = (r1 shr 8) and 7'u64
      let row2 = (row1 + 1'u64 + ((r1 shr 12) and 3'u64)) and 7'u64
      let isWriter = (t mod 3) != 0

      if isWriter:
        txs[t].ops[0] = LockOp(resId: makeResId(1, tbl, 0, 0), mode: lmIX)
        txs[t].ops[1] = LockOp(resId: makeResId(2, tbl, pg, 0), mode: lmIX)
        txs[t].ops[2] = LockOp(resId: makeResId(3, tbl, pg, row1), mode: lmS)
        txs[t].ops[3] = LockOp(resId: makeResId(3, tbl, pg, row1), mode: lmX) # upgrade
        txs[t].ops[4] = LockOp(resId: makeResId(3, tbl, pg, row2), mode: lmX)
        txs[t].opCount = 5
      else:
        txs[t].ops[0] = LockOp(resId: makeResId(1, tbl, 0, 0), mode: lmIS)
        txs[t].ops[1] = LockOp(resId: makeResId(2, tbl, pg, 0), mode: lmS)
        txs[t].ops[2] = LockOp(resId: makeResId(3, tbl, pg, row1), mode: lmS)
        txs[t].ops[3] = LockOp(resId: makeResId(3, tbl, pg, row2), mode: lmS)
        txs[t].opCount = 4

    let tks = runSchedule(lm, txs, nTx)
    if tks >= 0xDEAD0000'u64:
      return tks
    h = (h xor tks) * 1099511628211'u64
    for t in 0'i32 ..< nTx:
      h = (h xor uint64(txs[t].retries)) * 1099511628211'u64

  h
