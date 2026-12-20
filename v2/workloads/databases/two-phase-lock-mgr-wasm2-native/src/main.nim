{.push checks: off.}

import lock_table, tx_sim

var gLockMgr: LockManager

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  initLockManager(gLockMgr)
  var h = runAllWorkloads(gLockMgr)
  if h >= 0xDEAD0000'u64 and h <= 0xDEADFFFF'u64:
    return h
  if gLockMgr.totalDeadlocks == 0'u64 or gLockMgr.totalGrants == 0'u64 or gLockMgr.totalUpgrades == 0'u64:
    return 0xDEAD0009'u64

  h = fnvU64(h, gLockMgr.totalGrants)
  h = fnvU64(h, gLockMgr.totalUpgrades)
  h = fnvU64(h, gLockMgr.totalWaits)
  h = fnvU64(h, gLockMgr.totalDeadlocks)
  h = fnvU64(h, gLockMgr.totalReleases)
  h
