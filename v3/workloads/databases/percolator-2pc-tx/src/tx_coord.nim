# Percolator 2PC Coordinator: Prewrite, Primary Commit, Async Secondary Cleanup

import tso, mvcc_store

type
  TxMutation* = object
    key*: uint32
    newVal*: uint64
    kind*: WriteKind

  TxStats* = object
    committed*: uint64
    abortedPrewrite*: uint64
    abortedPrimaryLost*: uint64
    orphanedSecondaries*: uint64

proc prewriteKey(
  st: var TabletStore,
  mut: TxMutation,
  startTs: uint64,
  primaryKey: uint32,
  isPrimary: bool,
  ttlEpoch: uint32,
  currentEpoch: uint32
): bool =
  let k = mut.key
  if st.hasWriteConflict(k, startTs):
    return false
  if st.locks[int(k)].active:
    if not st.tryResolveLock(k, currentEpoch):
      return false

  st.putData(k, startTs, mut.newVal)
  st.setLock(k, LockCell(
    active: true,
    startTs: startTs,
    primaryKey: primaryKey,
    ttlEpoch: ttlEpoch,
    isPrimary: isPrimary,
    kind: mut.kind
  ))
  result = true

proc rollbackPrewritten(st: var TabletStore, muts: openArray[TxMutation], count: int, startTs: uint64) =
  for i in 0 ..< count:
    let k = muts[i].key
    if st.locks[int(k)].active and st.locks[int(k)].startTs == startTs:
      st.eraseDataAt(k, startTs)
      st.appendWrite(k, startTs, startTs, wkRollback)
      st.clearLock(k)

proc execute2pc*(
  st: var TabletStore,
  tso: var TimestampOracle,
  stats: var TxStats,
  muts: openArray[TxMutation],
  simulateCrashMode: uint32
): bool =
  # simulateCrashMode:
  #   0 = normal commit (primary + all secondaries)
  #   1 = coordinator crashes right after prewrite (leaves locks to expire & rollback)
  #   2 = coordinator crashes after primary commit (orphaned secondaries to roll-forward)
  if muts.len == 0:
    return true

  let startTs = tso.nextTs()
  let primaryKey = muts[0].key
  let ttlEpoch = tso.epoch + LOCK_TTL_EPOCHS

  # Phase 1: Prewrite primary first, then secondaries
  for i in 0 ..< muts.len:
    let ok = prewriteKey(st, muts[i], startTs, primaryKey, i == 0, ttlEpoch, tso.epoch)
    if not ok:
      rollbackPrewritten(st, muts, i, startTs)
      stats.abortedPrewrite += 1'u64
      st.conflicts += 1'u64
      return false

  if simulateCrashMode == 1'u32:
    # Simulate coordinator crash before primary commit
    stats.abortedPrewrite += 1'u64
    return false

  # Phase 2: Commit primary atomically at commitTs
  let commitTs = tso.nextTs()
  let pk = int(primaryKey)
  if not (st.locks[pk].active and st.locks[pk].startTs == startTs):
    rollbackPrewritten(st, muts, muts.len, startTs)
    stats.abortedPrimaryLost += 1'u64
    return false

  st.appendWrite(primaryKey, commitTs, startTs, muts[0].kind)
  st.clearLock(primaryKey)

  if simulateCrashMode == 2'u32:
    # Simulate coordinator crash after primary commit -> secondaries wait for lazy roll-forward
    stats.orphanedSecondaries += uint64(muts.len - 1)
    stats.committed += 1'u64
    return true

  # Async secondary cleanup
  for i in 1 ..< muts.len:
    let sk = muts[i].key
    if st.locks[int(sk)].active and st.locks[int(sk)].startTs == startTs:
      st.appendWrite(sk, commitTs, startTs, muts[i].kind)
      st.clearLock(sk)

  stats.committed += 1'u64
  result = true
