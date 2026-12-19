import beta_binom
import cbs_dmr

proc quantI32(v: float64, scale: float64): int32 =
  sat_f64_to_i32(v * scale)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  exn_cbs_reset()

  var rng = 0xB55E_0202_69E3_779B'u64
  var sites = synthesizeWgbsSites(rng)
  fitBetaBinomialSites(sites)
  let dmrs = callDmrsWithCbs(sites)
  let caught = exn_cbs_caught()

  # Verify genuine DMRs were called and Wasm 3.0 exception handlers recovered degenerate segments
  if dmrs.len < 4 or caught < 2:
    while true: discard

  var hdr: array[3, int32] = [int32(sites.len), int32(dmrs.len), caught]
  var h = xxh64(addr hdr[0], csize_t(sizeof(hdr)), 0xB55E0001'u64)

  for i in 0 ..< dmrs.len:
    let d = dmrs[i]
    var row: array[6, int32] = [
      d.startIdx, d.endIdx, d.startPos, d.endPos,
      quantI32(d.meanDiff, 100000.0),
      quantI32(d.areaStat, 1000.0)
    ]
    h = xxh64(addr row[0], csize_t(sizeof(row)), h)

  for i in countup(0, sites.len - 1, 4):
    var sw: array[3, int32] = [
      quantI32(sites[i].phiShrunk, 100000.0),
      quantI32(sites[i].waldStat, 10000.0),
      quantI32(sites[i].smoothedZ, 10000.0)
    ]
    h = xxh64(addr sw[0], csize_t(sizeof(sw)), h)

  h
