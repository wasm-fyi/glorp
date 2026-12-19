# Cicada Optimistic MVCC Engine: Inlined Reads, Optimistic Writes, Validation & Rapid GC
import cicada_types

proc cicada_validate_fast4_simd(
  expectedWtsLo: ptr uint32,
  observedWtsLo: ptr uint32,
  status: ptr uint32,
  n: int32
): int32 {.importc, cdecl.}

var
  gTuples*: array[NUM_TUPLES, TupleHead]
  gWorkers*: array[NUM_WORKERS, WorkerCtx]
  gVerPool*: array[VER_POOL_CAP, VersionNode]
  gPoolBump*: int32
  gGlobalEpoch*: uint64

  # Scratch buffers for SIMD validation
  gValExpLo: array[MAX_RW_SET, uint32]
  gValObsLo: array[MAX_RW_SET, uint32]
  gValStatus: array[MAX_RW_SET, uint32]

proc initCicadaDb*(initialBalance: int64) =
  gPoolBump = 0
  gGlobalEpoch = 1'u64

  for i in 0 ..< NUM_TUPLES:
    gTuples[i].latest.wts = 1'u64
    gTuples[i].latest.rts = 1'u64
    gTuples[i].latest.status = VS_COMMITTED
    gTuples[i].latest.deleted = 0'u32
    gTuples[i].latest.nextIdx = -1'i32
    gTuples[i].latest.ownerWorker = -1'i32
    gTuples[i].latest.payload = TuplePayload(
      balance: initialBalance,
      txCount: 0'i64,
      tag: uint64(i) * 0x9E3779B97F4A7C15'u64,
      checksum: uint64(initialBalance) xor uint64(i)
    )
    gTuples[i].abortCount = 0'u32
    gTuples[i].writeLockWorker = -1'i32

  for w in 0 ..< NUM_WORKERS:
    gWorkers[w].id = int32(w)
    gWorkers[w].phase = tpIdle
    gWorkers[w].activeTs = 0'u64
    gWorkers[w].localSeq = 1'u64
    gWorkers[w].backoffTicks = 0'u32
    gWorkers[w].abortStreak = 0'u32
    gWorkers[w].commits = 0'u64
    gWorkers[w].aborts = 0'u64
    gWorkers[w].inlineHits = 0'u64
    gWorkers[w].chainWalks = 0'u64
    gWorkers[w].gcReclaimed = 0'u64
    gWorkers[w].readLen = 0'i32
    gWorkers[w].writeLen = 0'i32
    gWorkers[w].gcHead = 0'i32
    gWorkers[w].gcTail = 0'i32
    gWorkers[w].gcCount = 0'i32
    gWorkers[w].freeHead = -1'i32
    gWorkers[w].rngState = 0xCAFE000012345678'u64 + uint64(w) * 0x9E3779B97F4A7C15'u64

proc allocVersionNode(w: var WorkerCtx): int32 =
  if w.freeHead >= 0'i32:
    let idx = w.freeHead
    w.freeHead = gVerPool[idx].nextIdx
    return idx
  if gPoolBump < int32(VER_POOL_CAP):
    let idx = gPoolBump
    gPoolBump += 1'i32
    return idx
  -1'i32

proc retireVersionNode(w: var WorkerCtx, idx: int32, retireTs: uint64) =
  if idx < 0'i32:
    return
  if w.gcCount < int32(GC_QUEUE_CAP):
    w.gcQueue[w.gcTail] = GcItem(nodeIdx: idx, retireTs: retireTs)
    w.gcTail = (w.gcTail + 1'i32) mod int32(GC_QUEUE_CAP)
    w.gcCount += 1'i32
  else:
    # Fallback immediate recycle if queue full
    gVerPool[idx].nextIdx = w.freeHead
    w.freeHead = idx
    w.gcReclaimed += 1'u64

proc minActiveTimestamp*(): uint64 =
  var m = not 0'u64
  for w in 0 ..< NUM_WORKERS:
    if gWorkers[w].phase != tpIdle and gWorkers[w].activeTs > 0'u64:
      if gWorkers[w].activeTs < m:
        m = gWorkers[w].activeTs
  if m == not 0'u64:
    m = gGlobalEpoch shl 16
  m

proc rapidGcWorker*(w: var WorkerCtx, safeTs: uint64) =
  while w.gcCount > 0'i32:
    let item = w.gcQueue[w.gcHead]
    if item.retireTs >= safeTs:
      break
    w.gcHead = (w.gcHead + 1'i32) mod int32(GC_QUEUE_CAP)
    w.gcCount -= 1'i32
    let idx = item.nodeIdx
    gVerPool[idx].status = VS_EMPTY
    gVerPool[idx].nextIdx = w.freeHead
    w.freeHead = idx
    w.gcReclaimed += 1'u64

proc pruneTupleChain*(w: var WorkerCtx, tid: int32, safeTs: uint64) =
  # Prune old versions below the oldest version <= safeTs so chains stay short
  var prevIdx = -1'i32
  var curIdx = gTuples[tid].latest.nextIdx
  var keptSafe = (gTuples[tid].latest.status == VS_COMMITTED and gTuples[tid].latest.wts <= safeTs)
  while curIdx >= 0'i32:
    let nextIdx = gVerPool[curIdx].nextIdx
    let isComm = gVerPool[curIdx].status == VS_COMMITTED
    let isAbort = gVerPool[curIdx].status == VS_ABORTED
    if isAbort or (keptSafe and isComm and gVerPool[curIdx].wts < safeTs):
      # Unlink curIdx and send to worker rapid GC queue
      if prevIdx < 0'i32:
        gTuples[tid].latest.nextIdx = nextIdx
      else:
        gVerPool[prevIdx].nextIdx = nextIdx
      w.retireVersionNode(curIdx, if isAbort: 0'u64 else: gVerPool[curIdx].wts)
    else:
      if isComm and gVerPool[curIdx].wts <= safeTs:
        keptSafe = true
      prevIdx = curIdx
    curIdx = nextIdx

proc allocTxTimestamp*(w: var WorkerCtx): uint64 =
  gGlobalEpoch += 1'u64
  w.localSeq += 1'u64
  (gGlobalEpoch shl 16) or ((w.localSeq and 0xFFF'u64) shl 4) or uint64(w.id)

proc readTuple*(w: var WorkerCtx, tid: int32, outPayload: var TuplePayload): bool =
  # Check own write-set first (read-your-own-writes)
  for i in 0 ..< int(w.writeLen):
    if w.writes[i].tupleId == tid:
      outPayload = w.writes[i].newPayload
      return true

  let ts = w.activeTs
  # Fast path: check inlined latest version in TupleHead
  if gTuples[tid].latest.status == VS_COMMITTED and gTuples[tid].latest.wts <= ts:
    outPayload = gTuples[tid].latest.payload
    if gTuples[tid].latest.rts < ts:
      gTuples[tid].latest.rts = ts
    w.inlineHits += 1'u64
    if w.readLen < int32(MAX_RW_SET):
      w.reads[w.readLen] = ReadEntry(tupleId: tid, observedWts: gTuples[tid].latest.wts, wasInline: true)
      w.readLen += 1'i32
    return true

  # Slow path: walk linked older version chain
  w.chainWalks += 1'u64
  var cur = gTuples[tid].latest.nextIdx
  while cur >= 0'i32:
    if gVerPool[cur].status == VS_COMMITTED and gVerPool[cur].wts <= ts:
      outPayload = gVerPool[cur].payload
      if gVerPool[cur].rts < ts:
        gVerPool[cur].rts = ts
      if w.readLen < int32(MAX_RW_SET):
        w.reads[w.readLen] = ReadEntry(tupleId: tid, observedWts: gVerPool[cur].wts, wasInline: false)
        w.readLen += 1'i32
      return true
    cur = gVerPool[cur].nextIdx

  false

proc stageWrite*(w: var WorkerCtx, tid: int32, newPayload: TuplePayload): bool =
  # Coalesce if already in write set
  for i in 0 ..< int(w.writeLen):
    if w.writes[i].tupleId == tid:
      w.writes[i].newPayload = newPayload
      return true

  # Check if another worker currently holds PENDING inline lock or newer wts (Cicada wound/abort rule)
  if gTuples[tid].writeLockWorker >= 0'i32 and gTuples[tid].writeLockWorker != w.id:
    return false
  if gTuples[tid].latest.status == VS_COMMITTED and gTuples[tid].latest.wts > w.activeTs:
    # A newer version already committed -> optimistic abort
    return false
  # Read-timestamp conflict check (Cicada OCC: cannot install version before latest.rts if overwriting latest)
  if gTuples[tid].latest.status == VS_COMMITTED and gTuples[tid].latest.rts > w.activeTs:
    return false

  let oldNodeIdx = w.allocVersionNode()
  if oldNodeIdx < 0'i32:
    return false

  # Demote current committed inline version into VersionNode chain
  gVerPool[oldNodeIdx] = gTuples[tid].latest
  let savedWts = gTuples[tid].latest.wts

  # Install new PENDING version directly inline in TupleHead
  gTuples[tid].latest.wts = w.activeTs
  gTuples[tid].latest.rts = w.activeTs
  gTuples[tid].latest.status = VS_PENDING
  gTuples[tid].latest.deleted = 0'u32
  gTuples[tid].latest.nextIdx = oldNodeIdx
  gTuples[tid].latest.ownerWorker = w.id
  gTuples[tid].latest.payload = newPayload
  gTuples[tid].writeLockWorker = w.id

  if w.writeLen < int32(MAX_RW_SET):
    w.writes[w.writeLen] = WriteEntry(
      tupleId: tid,
      newPayload: newPayload,
      prevInlineSaved: true,
      savedPrevWts: savedWts
    )
    w.writeLen += 1'i32
  true

proc abortTx*(w: var WorkerCtx) =
  # Roll back any PENDING inline versions installed by this worker
  for i in 0 ..< int(w.writeLen):
    let tid = w.writes[i].tupleId
    if gTuples[tid].writeLockWorker == w.id and gTuples[tid].latest.status == VS_PENDING:
      let prevIdx = gTuples[tid].latest.nextIdx
      if prevIdx >= 0'i32:
        # Restore demoted committed inline version & retire node to rapid GC
        gTuples[tid].latest = gVerPool[prevIdx]
        w.retireVersionNode(prevIdx, 0'u64)
      else:
        gTuples[tid].latest.status = VS_ABORTED
      gTuples[tid].writeLockWorker = -1'i32
    gTuples[tid].abortCount += 1'u32

  w.readLen = 0'i32
  w.writeLen = 0'i32
  w.aborts += 1'u64
  w.abortStreak += 1'u32
  # Cicada contention backoff: exponential ticks up to 16
  let shift = if w.abortStreak > 4'u32: 4'u32 else: w.abortStreak
  w.backoffTicks = (1'u32 shl shift) - 1'u32
  w.phase = tpBackoff

proc validateAndCommit*(w: var WorkerCtx): bool =
  let n = w.readLen
  if n > 0'i32:
    # Fast-path batch check via Wasm 3.0 relaxed-SIMD when all reads were inline & uncontended
    var allFastEligible = true
    for i in 0 ..< int(n):
      let tid = w.reads[i].tupleId
      if gTuples[tid].writeLockWorker == w.id:
        # Own write: verify saved previous inline version matches what we read
        gValExpLo[i] = uint32(w.reads[i].observedWts and 0xFFFFFFFF'u64)
        let prevIdx = gTuples[tid].latest.nextIdx
        if prevIdx >= 0'i32 and gVerPool[prevIdx].status == VS_COMMITTED:
          gValObsLo[i] = uint32(gVerPool[prevIdx].wts and 0xFFFFFFFF'u64)
          gValStatus[i] = VS_COMMITTED
        else:
          allFastEligible = false
          break
      elif gTuples[tid].latest.status == VS_COMMITTED and gTuples[tid].latest.wts == w.reads[i].observedWts:
        gValExpLo[i] = uint32(w.reads[i].observedWts and 0xFFFFFFFF'u64)
        gValObsLo[i] = uint32(gTuples[tid].latest.wts and 0xFFFFFFFF'u64)
        gValStatus[i] = gTuples[tid].latest.status
      else:
        allFastEligible = false
        break

    if allFastEligible:
      let simdOk = cicada_validate_fast4_simd(
        addr gValExpLo[0],
        addr gValObsLo[0],
        addr gValStatus[0],
        n
      )
      if simdOk == 0'i32:
        w.abortTx()
        return false
    else:
      # Full multi-version serializability validation across version chains
      let ts = w.activeTs
      for i in 0 ..< int(n):
        let tid = w.reads[i].tupleId
        let expWts = w.reads[i].observedWts
        # Check if any newer committed or foreign pending version exists <= ts
        var curLatest = gTuples[tid].latest
        if curLatest.status == VS_PENDING and curLatest.ownerWorker != w.id:
          if curLatest.wts <= ts:
            w.abortTx()
            return false
        if curLatest.status == VS_COMMITTED and curLatest.wts <= ts and curLatest.wts != expWts:
          w.abortTx()
          return false
        # Also verify our observed version wasn't superseded in chain <= ts
        var walk = curLatest.nextIdx
        while walk >= 0'i32:
          let v = gVerPool[walk]
          if v.status == VS_COMMITTED and v.wts <= ts:
            if v.wts != expWts and not (curLatest.ownerWorker == w.id and curLatest.status == VS_PENDING and v.wts == expWts):
              w.abortTx()
              return false
            break
          walk = v.nextIdx

  # Validation passed -> flip all staged PENDING versions to COMMITTED!
  let safeTs = minActiveTimestamp()
  for i in 0 ..< int(w.writeLen):
    let tid = w.writes[i].tupleId
    if gTuples[tid].writeLockWorker == w.id and gTuples[tid].latest.status == VS_PENDING:
      gTuples[tid].latest.status = VS_COMMITTED
      gTuples[tid].latest.wts = w.activeTs
      gTuples[tid].latest.rts = w.activeTs
      gTuples[tid].writeLockWorker = -1'i32
      w.pruneTupleChain(tid, safeTs)

  w.rapidGcWorker(safeTs)
  w.readLen = 0'i32
  w.writeLen = 0'i32
  w.commits += 1'u64
  w.abortStreak = 0'u32
  w.phase = tpIdle
  true
