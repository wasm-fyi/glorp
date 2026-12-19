# Multi-Worker Skewed Zipfian OLTP Workload Scheduler for Cicada MVCC
import cicada_types, cicada_engine

proc nextRng(w: var WorkerCtx): uint64 {.inline.} =
  var z = w.rngState + 0x9e3779b97f4a7c15'u64
  w.rngState = z
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc genHotKey(w: var WorkerCtx): int32 =
  let r = w.nextRng()
  # 75% traffic hits hot 16 tuples (creates real MVCC contention & backoff!)
  if (r and 3'u64) != 0'u64:
    int32((r shr 8) mod 16'u64)
  else:
    int32((r shr 8) mod uint64(NUM_TUPLES))

proc genDistinctWork(w: var WorkerCtx): TxWorkItem =
  var it: TxWorkItem
  let r = w.nextRng()
  let mode = r mod 10'u64
  if mode < 6'u64:
    it.kind = 0'u8 # 2-key bank transfer
    it.k0 = w.genHotKey()
    it.k1 = w.genHotKey()
    while it.k1 == it.k0:
      it.k1 = (it.k1 + 1'i32) mod int32(NUM_TUPLES)
    it.amount = int64(((r shr 16) mod 50'u64) + 1'u64)
  elif mode < 8'u64:
    it.kind = 2'u8 # 3-key hub split transfer
    it.k0 = w.genHotKey()
    it.k1 = (it.k0 + 1'i32) mod int32(NUM_TUPLES)
    it.k2 = (it.k0 + 7'i32) mod int32(NUM_TUPLES)
    it.amount = int64(((r shr 20) mod 20'u64) + 2'u64)
  else:
    it.kind = 1'u8 # 4-key read-only snapshot audit
    it.k0 = int32((r shr 8) mod uint64(NUM_TUPLES))
    it.k1 = int32((r shr 16) mod uint64(NUM_TUPLES))
    it.k2 = int32((r shr 24) mod uint64(NUM_TUPLES))
    it.k3 = int32((r shr 32) mod uint64(NUM_TUPLES))
  it

proc executeReadWritePhase(w: var WorkerCtx): bool =
  var p0, p1, p2, p3: TuplePayload
  if w.item.kind == 0'u8:
    if not w.readTuple(w.item.k0, p0): return false
    if not w.readTuple(w.item.k1, p1): return false
    p0.balance -= w.item.amount
    p0.txCount += 1'i64
    p0.checksum = uint64(p0.balance) xor p0.tag
    p1.balance += w.item.amount
    p1.txCount += 1'i64
    p1.checksum = uint64(p1.balance) xor p1.tag
    if not w.stageWrite(w.item.k0, p0): return false
    if not w.stageWrite(w.item.k1, p1): return false
    return true
  elif w.item.kind == 2'u8:
    if not w.readTuple(w.item.k0, p0): return false
    if not w.readTuple(w.item.k1, p1): return false
    if not w.readTuple(w.item.k2, p2): return false
    let half = w.item.amount div 2'i64
    let rem = w.item.amount - half
    p0.balance -= w.item.amount
    p0.txCount += 1'i64
    p0.checksum = uint64(p0.balance) xor p0.tag
    p1.balance += half
    p1.txCount += 1'i64
    p1.checksum = uint64(p1.balance) xor p1.tag
    p2.balance += rem
    p2.txCount += 1'i64
    p2.checksum = uint64(p2.balance) xor p2.tag
    if not w.stageWrite(w.item.k0, p0): return false
    if not w.stageWrite(w.item.k1, p1): return false
    if not w.stageWrite(w.item.k2, p2): return false
    return true
  else:
    if not w.readTuple(w.item.k0, p0): return false
    if not w.readTuple(w.item.k1, p1): return false
    if not w.readTuple(w.item.k2, p2): return false
    if not w.readTuple(w.item.k3, p3): return false
    discard p0.balance + p1.balance + p2.balance + p3.balance
    return true

type
  WorkloadSummary* = object
    commits*: uint64
    aborts*: uint64
    inlineHits*: uint64
    chainWalks*: uint64
    gcReclaimed*: uint64
    totalBalance*: int64
    totalTxCount*: int64

proc runCicadaWorkload*(targetCommits: uint64): WorkloadSummary =
  const INIT_BAL = 10000'i64
  initCicadaDb(INIT_BAL)

  var totalCommits = 0'u64
  var tick = 0'u64

  # Interleave 8 workers step-by-step across BEGIN -> READ/WRITE -> VALIDATE/COMMIT
  # so concurrent transactions actively overlap and exercise Cicada validation & backoff!
  while totalCommits < targetCommits and tick < 100000'u64:
    tick += 1'u64
    for wi in 0 ..< NUM_WORKERS:
      let wIdx = (wi + int(tick)) mod NUM_WORKERS
      case gWorkers[wIdx].phase
      of tpIdle:
        if totalCommits < targetCommits:
          gWorkers[wIdx].item = gWorkers[wIdx].genDistinctWork()
          gWorkers[wIdx].activeTs = gWorkers[wIdx].allocTxTimestamp()
          gWorkers[wIdx].readLen = 0'i32
          gWorkers[wIdx].writeLen = 0'i32
          gWorkers[wIdx].phase = tpReadWrite
      of tpBackoff:
        if gWorkers[wIdx].backoffTicks > 0'u32:
          gWorkers[wIdx].backoffTicks -= 1'u32
        else:
          # Retry same transaction with a fresh timestamp after backoff
          gWorkers[wIdx].activeTs = gWorkers[wIdx].allocTxTimestamp()
          gWorkers[wIdx].readLen = 0'i32
          gWorkers[wIdx].writeLen = 0'i32
          gWorkers[wIdx].phase = tpReadWrite
      of tpReadWrite:
        if gWorkers[wIdx].executeReadWritePhase():
          gWorkers[wIdx].phase = tpValidate
        else:
          gWorkers[wIdx].abortTx()
      of tpValidate:
        if gWorkers[wIdx].validateAndCommit():
          totalCommits += 1'u64

  # Final rapid GC drain at end of epoch
  let endTs = (gGlobalEpoch + 10'u64) shl 16
  for wIdx in 0 ..< NUM_WORKERS:
    for tid in 0 ..< NUM_TUPLES:
      gWorkers[wIdx].pruneTupleChain(int32(tid), endTs)
    gWorkers[wIdx].rapidGcWorker(endTs)

  var sum: WorkloadSummary
  for wIdx in 0 ..< NUM_WORKERS:
    sum.commits += gWorkers[wIdx].commits
    sum.aborts += gWorkers[wIdx].aborts
    sum.inlineHits += gWorkers[wIdx].inlineHits
    sum.chainWalks += gWorkers[wIdx].chainWalks
    sum.gcReclaimed += gWorkers[wIdx].gcReclaimed
  for tid in 0 ..< NUM_TUPLES:
    sum.totalBalance += gTuples[tid].latest.payload.balance
    sum.totalTxCount += gTuples[tid].latest.payload.txCount
  sum
