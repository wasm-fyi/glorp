# Bigtable-style 3-column MVCC Tablet Store: data, lock, write

const
  NUM_KEYS* = 1024
  MAX_VERSIONS* = 24
  LOCK_TTL_EPOCHS* = 3'u32

type
  WriteKind* = enum
    wkNone = 0
    wkPut = 1
    wkDelete = 2
    wkRollback = 3

  DataCell* = object
    ts*: uint64
    val*: uint64

  WriteCell* = object
    commitTs*: uint64
    startTs*: uint64
    kind*: WriteKind

  LockCell* = object
    active*: bool
    startTs*: uint64
    primaryKey*: uint32
    ttlEpoch*: uint32
    isPrimary*: bool
    kind*: WriteKind

  TabletStore* = object
    dataCols*: array[NUM_KEYS, array[MAX_VERSIONS, DataCell]]
    dataLen*: array[NUM_KEYS, uint16]
    writeCols*: array[NUM_KEYS, array[MAX_VERSIONS, WriteCell]]
    writeLen*: array[NUM_KEYS, uint16]
    locks*: array[NUM_KEYS, LockCell]
    lockTsLo*: array[NUM_KEYS, uint32]
    rollbacks*: uint64
    rollForwards*: uint64
    conflicts*: uint64

proc initTablet*(st: var TabletStore, initialBalance: uint64) =
  for k in 0 ..< NUM_KEYS:
    st.dataLen[k] = 1'u16
    st.dataCols[k][0] = DataCell(ts: 2'u64, val: initialBalance)
    st.writeLen[k] = 1'u16
    st.writeCols[k][0] = WriteCell(commitTs: 4'u64, startTs: 2'u64, kind: wkPut)
    st.locks[k] = LockCell(active: false)
    st.lockTsLo[k] = 0'u32
  st.rollbacks = 0'u64
  st.rollForwards = 0'u64
  st.conflicts = 0'u64

proc putData*(st: var TabletStore, key: uint32, startTs: uint64, val: uint64) =
  let k = int(key)
  let n = int(st.dataLen[k])
  if n < MAX_VERSIONS:
    st.dataCols[k][n] = DataCell(ts: startTs, val: val)
    st.dataLen[k] = uint16(n + 1)
  else:
    # Compact oldest slot (keep index 0..MAX_VERSIONS-2 shifted)
    for i in 0 ..< (MAX_VERSIONS - 1):
      st.dataCols[k][i] = st.dataCols[k][i + 1]
    st.dataCols[k][MAX_VERSIONS - 1] = DataCell(ts: startTs, val: val)

proc eraseDataAt*(st: var TabletStore, key: uint32, startTs: uint64) =
  let k = int(key)
  let n = int(st.dataLen[k])
  for i in countdown(n - 1, 0):
    if st.dataCols[k][i].ts == startTs:
      for j in i ..< (n - 1):
        st.dataCols[k][j] = st.dataCols[k][j + 1]
      st.dataLen[k] = uint16(n - 1)
      return

proc appendWrite*(st: var TabletStore, key: uint32, commitTs: uint64, startTs: uint64, kind: WriteKind) =
  let k = int(key)
  let n = int(st.writeLen[k])
  if n < MAX_VERSIONS:
    st.writeCols[k][n] = WriteCell(commitTs: commitTs, startTs: startTs, kind: kind)
    st.writeLen[k] = uint16(n + 1)
  else:
    for i in 0 ..< (MAX_VERSIONS - 1):
      st.writeCols[k][i] = st.writeCols[k][i + 1]
    st.writeCols[k][MAX_VERSIONS - 1] = WriteCell(commitTs: commitTs, startTs: startTs, kind: kind)

proc setLock*(st: var TabletStore, key: uint32, lock: LockCell) =
  let k = int(key)
  st.locks[k] = lock
  st.lockTsLo[k] = if lock.active: uint32(lock.startTs and 0xFFFF_FFFF'u64) else: 0'u32

proc clearLock*(st: var TabletStore, key: uint32) =
  let k = int(key)
  st.locks[k].active = false
  st.lockTsLo[k] = 0'u32

proc findWriteByStartTs*(st: var TabletStore, key: uint32, startTs: uint64): WriteCell =
  let k = int(key)
  let n = int(st.writeLen[k])
  for i in countdown(n - 1, 0):
    if st.writeCols[k][i].startTs == startTs:
      return st.writeCols[k][i]
  result = WriteCell(commitTs: 0'u64, startTs: 0'u64, kind: wkNone)

proc latestWriteCommitTs*(st: var TabletStore, key: uint32): uint64 =
  let k = int(key)
  let n = int(st.writeLen[k])
  if n == 0:
    return 0'u64
  result = st.writeCols[k][n - 1].commitTs

proc hasWriteConflict*(st: var TabletStore, key: uint32, startTs: uint64): bool =
  let k = int(key)
  let n = int(st.writeLen[k])
  for i in countdown(n - 1, 0):
    let w = st.writeCols[k][i]
    if w.commitTs >= startTs and w.kind != wkRollback:
      return true
  result = false

# Percolator lazy lock resolution: checks primary lock / write record and either
# rolls forward secondary lock or rolls back expired lock. Returns true if resolved.
proc tryResolveLock*(st: var TabletStore, key: uint32, currentEpoch: uint32): bool =
  let k = int(key)
  if not st.locks[k].active:
    return true
  let lck = st.locks[k]
  let pk = lck.primaryKey

  if lck.isPrimary:
    if currentEpoch >= lck.ttlEpoch:
      # Primary lock expired -> roll back
      st.eraseDataAt(key, lck.startTs)
      st.appendWrite(key, lck.startTs, lck.startTs, wkRollback)
      st.clearLock(key)
      st.rollbacks += 1'u64
      return true
    return false

  # Secondary lock: inspect primary key state
  let pLock = st.locks[int(pk)]
  if pLock.active and pLock.startTs == lck.startTs:
    if currentEpoch >= pLock.ttlEpoch:
      # Primary expired -> roll back primary first, then secondary
      st.eraseDataAt(pk, pLock.startTs)
      st.appendWrite(pk, pLock.startTs, pLock.startTs, wkRollback)
      st.clearLock(pk)
      st.eraseDataAt(key, lck.startTs)
      st.appendWrite(key, lck.startTs, lck.startTs, wkRollback)
      st.clearLock(key)
      st.rollbacks += 2'u64
      return true
    return false

  # Check if primary committed
  let pw = st.findWriteByStartTs(pk, lck.startTs)
  if pw.kind == wkPut or pw.kind == wkDelete:
    # Roll-forward secondary lock using primary's commitTs
    st.appendWrite(key, pw.commitTs, lck.startTs, lck.kind)
    st.clearLock(key)
    st.rollForwards += 1'u64
    return true

  # Primary either rolled back or expired without write record
  if currentEpoch >= lck.ttlEpoch or pw.kind == wkRollback:
    st.eraseDataAt(key, lck.startTs)
    st.appendWrite(key, lck.startTs, lck.startTs, wkRollback)
    st.clearLock(key)
    st.rollbacks += 1'u64
    return true

  result = false

proc snapshotRead*(st: var TabletStore, key: uint32, readTs: uint64, currentEpoch: uint32, outVal: var uint64): bool =
  let k = int(key)
  if st.locks[k].active and st.locks[k].startTs <= readTs:
    if not st.tryResolveLock(key, currentEpoch):
      st.conflicts += 1'u64
      return false

  let n = int(st.writeLen[k])
  for i in countdown(n - 1, 0):
    let w = st.writeCols[k][i]
    if w.commitTs <= readTs and w.kind == wkPut:
      let dn = int(st.dataLen[k])
      for j in countdown(dn - 1, 0):
        if st.dataCols[k][j].ts == w.startTs:
          outVal = st.dataCols[k][j].val
          return true
  result = false
