## Institutional FX ECN Aggregator Benchmark Entry Point.

import types, lp_throttler, last_look

proc glorpHeapReset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}
proc xxh64(input: pointer; len: csize_t; seed: uint64): uint64 {.importc: "XXH64", header: "xxhash.h".}

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc nextUniform(state: var uint64): float64 =
  let r = splitmix64(state) shr 11
  float64(r) * (1.0 / 9007199254740992.0)

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()

  let pairs = initPairs()
  var cfgs: array[NumLps, LpConfig]
  var risk: array[NumLps, LpRiskView]
  initLpConfigs(cfgs, risk)

  var slots: array[NumPairs, array[NumLps, LpQuoteSlot]]
  var mids: array[NumPairs, float64]
  for p in 0 ..< NumPairs:
    mids[p] = pairs[p].baseMid

  var stats = EcnStats()
  var rng = 0x4658_4543_4e5f_3330'u64
  var nowUs = 1_000_000'u64
  var digest = 0x243f6a8885a308d3'u64

  const TotalTicks = 18000
  for tick in 0 ..< TotalTicks:
    let dtUs = 120'u64 + (splitmix64(rng) mod 360'u64)
    nowUs += dtUs

    let pIdx = int(splitmix64(rng) mod uint64(NumPairs))
    let lpIdx = int(splitmix64(rng) mod uint64(NumLps))

    # Mean-reverting Ornstein-Uhlenbeck + jump drift mid price evolution
    let u = nextUniform(rng) - 0.5
    let rev = (pairs[pIdx].baseMid - mids[pIdx]) * 0.002
    let stepPips = u * pairs[pIdx].volBps * 0.15
    mids[pIdx] += stepPips * pairs[pIdx].pipSize + rev

    let skewJitter = (nextUniform(rng) - 0.5) * 0.45
    let sizeScale = 0.75 + nextUniform(rng) * 1.25

    stats.totalQuotesIn += 1'u64
    discard ingestLpQuote(
      cfgs, slots, pIdx, lpIdx, nowUs, mids[pIdx], pairs[pIdx].pipSize, skewJitter, sizeScale
    )

    if (tick and 127) == 0:
      decayRejectPenalties(risk, 25000'u64)
      # Periodic credit line reset simulating prime-brokerage netting cycle
      if (tick and 1023) == 0:
        for i in 0 ..< NumLps:
          risk[i].creditRemaining = cfgs[i].creditLimit

    # Client sweep every 8 quote events (2,250 sweeps)
    if (tick and 7) == 7:
      let sweepPair = (pIdx + (tick shr 3)) mod NumPairs
      let isBuy = (splitmix64(rng) and 1'u64) == 0'u64
      let orderQty = 1_500_000.0 + nextUniform(rng) * 8_500_000.0
      # Short-horizon adverse/favorable drift during LP hold window (pips/ms)
      let driftPipsPerMs = (nextUniform(rng) - 0.46) * 0.012
      let driftPerMs = driftPipsPerMs * pairs[sweepPair].pipSize

      let (vwap, filled) = runClientSweep(
        cfgs, slots, risk, sweepPair, pairs[sweepPair], nowUs,
        mids[sweepPair], driftPerMs, isBuy, orderQty, stats
      )
      let qVwap = quantizePipSat(vwap, 100000.0)
      let qFill = quantizePipSat(filled, 0.001)
      digest = digest xor (uint64(uint32(qVwap)) or (uint64(uint32(qFill)) shl 32))
      digest *= 1099511628211'u64

  let hRisk = xxh64(addr risk[0], csize_t(sizeof(risk)), digest)
  let hStats = xxh64(addr stats, csize_t(sizeof(stats)), hRisk)
  hStats xor uint64(quantizePipSat(stats.totalShortfallPips, 10000.0))
