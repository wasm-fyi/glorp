import treasury_types
import zba_pool

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

proc mixHash(h: uint64, val: int64): uint64 =
  var v = val
  XXH64(addr v, csize_t(sizeof(v)), h)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var digest = 0x5A42415F504F4F4C'u64 # "ZBA_POOL"

  for day in 0'i32 ..< 5'i32:
    let summary = runTreasuryDay(day)
    digest = mixHash(digest, summary.totalSweptEurCents)
    digest = mixHash(digest, summary.totalIcVolumeCents)
    digest = mixHash(digest, int64(summary.cappedCount))
    digest = mixHash(digest, int64(summary.transferCount))
    digest = mixHash(digest, summary.poolResult.netPoolBalanceEurCents)
    digest = mixHash(digest, int64(summary.poolResult.grossStandaloneInterestEur * 100.0))
    digest = mixHash(digest, int64(summary.poolResult.pooledInterestEur * 100.0))
    digest = mixHash(digest, int64(summary.poolResult.dailyInterestSavingsEur * 100.0))
    for b in summary.poolResult.participantBenefitsEur:
      digest = mixHash(digest, int64(b * 100.0))
    for m in summary.masterClosingCents:
      digest = mixHash(digest, m)

  digest
