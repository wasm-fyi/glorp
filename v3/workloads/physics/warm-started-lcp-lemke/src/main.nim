import contact_network

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc lcpMmReset() {.importc: "lcp_mm_reset", cdecl.}
proc lcpMmWarmSaves(): cint {.importc: "lcp_mm_warm_saves", cdecl.}
proc lemkeXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "lemke_xxh64", cdecl.}
proc lemkeTrap() {.importc: "lemke_trap", cdecl, noreturn.}

proc quantizeF64(v: float64, scale: float64): uint64 =
  var s = v * scale
  if s > 1.0e14: s = 1.0e14
  if s < -1.0e14: s = -1.0e14
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  lcpMmReset()

  let s1 = runHighMassRatioTower()
  let s2 = runKeystoneArchBridge()
  let s3 = runCompressedChain()

  if s1.impulseSum <= 0.0 or s2.impulseSum <= 0.0 or s3.impulseSum <= 0.0:
    lemkeTrap()
  if s1.maxCompErr > 1.0e-7 or s2.maxCompErr > 1.0e-7 or s3.maxCompErr > 1.0e-7:
    lemkeTrap()
  if s1.totalPivots == 0 or s2.totalPivots == 0 or s3.totalPivots == 0:
    lemkeTrap()

  var words = [
    uint64(s1.totalPivots),
    uint64(s1.totalWarmHits),
    quantizeF64(s1.impulseSum, 100.0),
    quantizeF64(s1.kineticEnergy, 100.0),
    quantizeF64(s1.posChecksum, 10000.0),
    uint64(s2.totalPivots),
    uint64(s2.totalWarmHits),
    quantizeF64(s2.impulseSum, 100.0),
    quantizeF64(s2.kineticEnergy, 100.0),
    quantizeF64(s2.posChecksum, 10000.0),
    uint64(s3.totalPivots),
    uint64(s3.totalWarmHits),
    quantizeF64(s3.impulseSum, 100.0),
    quantizeF64(s3.kineticEnergy, 100.0),
    quantizeF64(s3.posChecksum, 10000.0),
    uint64(lcpMmWarmSaves())
  ]
  lemkeXxh64(addr words[0], csize_t(sizeof(words)), 0x1e3ce1c90001'u64)
