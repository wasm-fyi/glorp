import tso, mvcc_store, tx_coord

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc perc_simd_count_blocking_locks(lockTsLo: ptr uint32, count: uint32, readTsLo: uint32): uint32 {.importc, cdecl.}
proc perc_simd_balance_digest(vals: ptr uint64, count: uint32): uint64 {.importc, cdecl.}

var
  gStore: TabletStore
  gTso: TimestampOracle
  gStats: TxStats
  gSnapshotVals: array[NUM_KEYS, uint64]

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  result = z xor (z shr 31)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()

  const INIT_BAL = 10000'u64
  initTso(gTso)
  initTablet(gStore, INIT_BAL)
  gStats = TxStats()

  var rng = 0x20261218CAFEBABE'u64
  var acc = 0x517CC1B727220A95'u64
  var readHits = 0'u64

  # Execute 5,000 multi-key Percolator transactions (transfers + 3-way splits)
  for step in 0 ..< 5000:
    if (step and 31) == 0:
      gTso.advanceEpoch(1'u32)

    let r0 = splitmix64(rng)
    let r1 = splitmix64(rng)
    let kA = uint32(r0 mod uint64(NUM_KEYS))
    var kB = uint32(r1 mod uint64(NUM_KEYS))
    if kB == kA:
      kB = (kA + 1'u32) mod uint32(NUM_KEYS)

    let readTs = gTso.nextTs()
    var balA = 0'u64
    var balB = 0'u64
    if gStore.snapshotRead(kA, readTs, gTso.epoch, balA) and
       gStore.snapshotRead(kB, readTs, gTso.epoch, balB):
      readHits += 1'u64
      let delta = (r0 shr 16) mod 250'u64 + 1'u64
      if balA >= delta:
        let crashMode =
          if (step mod 47) == 0: 1'u32
          elif (step mod 29) == 0: 2'u32
          else: 0'u32

        if (step and 7) == 0:
          var kC = (kB + 7'u32) mod uint32(NUM_KEYS)
          if kC == kA:
            kC = (kB + 13'u32) mod uint32(NUM_KEYS)
          var balC = 0'u64
          if gStore.snapshotRead(kC, readTs, gTso.epoch, balC):
            let d1 = delta div 2'u64
            let d2 = delta - d1
            var muts = [
              TxMutation(key: kA, newVal: balA - delta, kind: wkPut),
              TxMutation(key: kB, newVal: balB + d1, kind: wkPut),
              TxMutation(key: kC, newVal: balC + d2, kind: wkPut)
            ]
            discard execute2pc(gStore, gTso, gStats, muts, crashMode)
        else:
          var muts = [
            TxMutation(key: kA, newVal: balA - delta, kind: wkPut),
            TxMutation(key: kB, newVal: balB + delta, kind: wkPut)
          ]
          discard execute2pc(gStore, gTso, gStats, muts, crashMode)

    if (step mod 100) == 99:
      let snapTs = gTso.currentTs
      let blocked = perc_simd_count_blocking_locks(
        addr gStore.lockTsLo[0],
        uint32(NUM_KEYS),
        uint32(snapTs and 0xFFFF_FFFF'u64)
      )
      acc = fnv1a64(acc, uint64(blocked))

  # Advance epoch past TTL to resolve any remaining crashed/orphaned locks
  gTso.advanceEpoch(LOCK_TTL_EPOCHS + 1'u32)
  let finalTs = gTso.nextTs()
  var totalBalance = 0'u64
  for k in 0 ..< NUM_KEYS:
    var v = 0'u64
    if not gStore.snapshotRead(uint32(k), finalTs, gTso.epoch, v):
      return 0xDEAD0001'u64 xor uint64(k)
    gSnapshotVals[k] = v
    totalBalance += v

  # Conservation invariant: sum of all account balances must equal NUM_KEYS * INIT_BAL
  if totalBalance != uint64(NUM_KEYS) * INIT_BAL:
    return 0xDEAD0002'u64 xor totalBalance

  let simdDigest = perc_simd_balance_digest(addr gSnapshotVals[0], uint32(NUM_KEYS))
  let xxh = XXH64(addr gSnapshotVals[0], csize_t(NUM_KEYS * sizeof(uint64)), 0x1337'u64)

  acc = fnv1a64(acc, totalBalance)
  acc = fnv1a64(acc, simdDigest)
  acc = fnv1a64(acc, xxh)
  acc = fnv1a64(acc, readHits)
  acc = fnv1a64(acc, gStats.committed)
  acc = fnv1a64(acc, gStats.abortedPrewrite)
  acc = fnv1a64(acc, gStore.rollbacks)
  acc = fnv1a64(acc, gStore.rollForwards)
  result = acc
