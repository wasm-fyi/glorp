## FX ECN LP Quote Throttler, Staleness Filter, and Effective-Price Ladder Builder

import types

proc ingestLpQuote*(
  cfgs: var array[NumLps, LpConfig];
  slots: var array[NumPairs, array[NumLps, LpQuoteSlot]];
  pairIdx: int;
  lpIdx: int;
  tsUs: uint64;
  midPrice: float64;
  pipSize: float64;
  skewJitterPips: float64;
  sizeScale: float64
): bool =
  ## Token-bucket + minimum-interval LP quote throttler.
  ## Returns true if quote is admitted to the book, false if throttled.
  let dtUs = if tsUs >= cfgs[lpIdx].lastQuoteTsUs:
    tsUs - cfgs[lpIdx].lastQuoteTsUs
  else:
    0'u64

  # Refill token bucket
  let refill = float64(dtUs) * cfgs[lpIdx].tokenRefillPerUs
  var tok = cfgs[lpIdx].bucketTokens + refill
  if tok > cfgs[lpIdx].bucketCapacity:
    tok = cfgs[lpIdx].bucketCapacity
  cfgs[lpIdx].bucketTokens = tok

  # Enforce minimum inter-quote cadence and token budget
  if cfgs[lpIdx].lastQuoteTsUs > 0'u64 and dtUs < cfgs[lpIdx].minQuoteIntervalUs:
    cfgs[lpIdx].throttledCount += 1'u64
    return false
  if tok < 1.0:
    cfgs[lpIdx].throttledCount += 1'u64
    return false

  cfgs[lpIdx].bucketTokens = tok - 1.0
  cfgs[lpIdx].lastQuoteTsUs = tsUs
  cfgs[lpIdx].acceptedQuoteCount += 1'u64

  let halfSpread = (cfgs[lpIdx].baseSpreadPips * 0.5) * pipSize
  let skew = skewJitterPips * pipSize

  var slot = addr slots[pairIdx][lpIdx]
  slot.active = true
  slot.quoteTsUs = tsUs

  for r in 0 ..< RungsPerLp:
    let tierStep = float64(r) * 0.35 * pipSize
    let rungQty = (1_000_000.0 + float64(r) * 2_000_000.0) * sizeScale
    slot.bidPrices[r] = midPrice - halfSpread - tierStep + skew
    slot.askPrices[r] = midPrice + halfSpread + tierStep + skew
    slot.bidSizes[r] = rungQty
    slot.askSizes[r] = rungQty
  true

proc decayRejectPenalties*(risk: var array[NumLps, LpRiskView]; dtUs: uint64) =
  ## Exponential decay of reject-skew penalties and gradual credit replenishment.
  let dtSec = float64(dtUs) * 1.0e-6
  if dtSec <= 0.0:
    return
  let decay = 1.0 - (dtSec * 0.45)
  let factor = if decay < 0.70: 0.70 else: decay
  for i in 0 ..< NumLps:
    risk[i].rejectEwma *= factor
    risk[i].skewPenaltyPips = risk[i].rejectEwma * 1.85

proc buildEffectiveLadder*(
  cfgs: array[NumLps, LpConfig];
  slots: array[NumPairs, array[NumLps, LpQuoteSlot]];
  risk: array[NumLps, LpRiskView];
  pairIdx: int;
  nowUs: uint64;
  pipSize: float64;
  isAskSide: bool;
  rungsOut: var array[MaxSideRungs, BookRung]
): tuple[count: int32, bestEff: float64] =
  ## Builds and insertion-sorts the effective all-in price ladder across all LPs,
  ## filtering stale quotes and applying hold-time + reject-skew penalties.
  var n: int32 = 0
  for lp in 0 ..< NumLps:
    let s = slots[pairIdx][lp]
    if not s.active:
      continue
    if nowUs > s.quoteTsUs and (nowUs - s.quoteTsUs) > cfgs[lp].staleTtlUs:
      continue
    if risk[lp].creditRemaining <= 1000.0:
      continue

    let holdCostPips = float64(cfgs[lp].holdWindowUs) * 0.0000018
    let penaltyPips = risk[lp].skewPenaltyPips + holdCostPips

    for r in 0 ..< RungsPerLp:
      let rawP = if isAskSide: s.askPrices[r] else: s.bidPrices[r]
      let qty = if isAskSide: s.askSizes[r] else: s.bidSizes[r]
      let effP = if isAskSide:
        rawP + penaltyPips * pipSize
      else:
        rawP - penaltyPips * pipSize
      rungsOut[n] = BookRung(
        lpId: int32(lp),
        rungIdx: int32(r),
        rawPrice: rawP,
        effPrice: effP,
        availQty: qty,
        quoteTsUs: s.quoteTsUs
      )
      n += 1

  # Insertion sort by effective price (ascending for asks, descending for bids)
  for i in 1 ..< int(n):
    let key = rungsOut[i]
    var j = i - 1
    while j >= 0:
      let swapNeeded = if isAskSide:
        rungsOut[j].effPrice > key.effPrice
      else:
        rungsOut[j].effPrice < key.effPrice
      if not swapNeeded:
        break
      rungsOut[j + 1] = rungsOut[j]
      j -= 1
    rungsOut[j + 1] = key

  let best = if n > 0: rungsOut[0].effPrice else: 0.0
  (n, best)
