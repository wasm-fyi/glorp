{.push checks: off.}

import std/deques
import tax_lots

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

proc fnv64(hIn, v: uint64): uint64 {.inline.} =
  (hIn xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc verifyWashSaleKat(): bool =
  ## IRS Pub 550 wash sale verification + basis conservation check
  # Case 1: Buy 100 sh @ $50 on day 1, Buy 100 sh @ $40 on day 15, Sell 100 sh (FIFO lot1) @ $35 on day 20.
  # Loss = $1500 ($3500 - $5000). Replacement lot (day 15, within -30 days) absorbs $1500 disallowed loss -> new basis = $5500!
  # Then sell remaining 100 sh @ $60 on day 400: holding period includes 19 tacked days (385 + 19 = 404 > 365 -> long-term!),
  # gain = $6000 - $5500 = +$500!
  var l = initTaxLedger()
  l.processBuy(TradeEvent(ticker: 0, day: 1, kind: tkBuy, qty: 100, priceCents: 5000))
  l.processBuy(TradeEvent(ticker: 0, day: 15, kind: tkBuy, qty: 100, priceCents: 4000))
  l.processSell(TradeEvent(ticker: 0, day: 20, kind: tkSell, qty: 100, priceCents: 3500), mmFifo)

  let s1 = l.summarizeLedger()
  if s1.disallowedLossCents != 150000'i64 or s1.shortTermGainCents != 0'i64:
    return false
  if s1.openBasisCents != 550000'i64:
    return false

  l.processSell(TradeEvent(ticker: 0, day: 400, kind: tkSell, qty: 100, priceCents: 6000), mmFifo)
  let s2 = l.summarizeLedger()
  if not l.matches[1].isLongTerm or s2.longTermGainCents != 50000'i64:
    return false

  # Case 2: Subsequent (+30 day) replacement purchase after loss sale
  var l2 = initTaxLedger()
  l2.processBuy(TradeEvent(ticker: 1, day: 10, kind: tkBuy, qty: 100, priceCents: 10000))
  l2.processSell(TradeEvent(ticker: 1, day: 100, kind: tkSell, qty: 100, priceCents: 8000), mmFifo) # -$2000 loss
  l2.processBuy(TradeEvent(ticker: 1, day: 118, kind: tkBuy, qty: 60, priceCents: 8200))           # 60% replacement -> $1200 deferred
  let s3 = l2.summarizeLedger()
  if s3.disallowedLossCents != 120000'i64 or s3.shortTermGainCents != -80000'i64:
    return false
  # Conservation: openBasis + realizedBasis - disallowed == totalBuyCost
  if (s3.openBasisCents + s3.realizedBasisCents - s3.disallowedLossCents) != s3.totalBuyCostCents:
    return false

  true

proc runPortfolioSimulation(meth: MatchMethod; seed: uint64; h: var uint64): bool =
  var ledger = initTaxLedger()
  var rng = seed
  var prices: array[NUM_TICKERS, int64]
  var holdings: array[NUM_TICKERS, int64]
  for t in 0 ..< NUM_TICKERS:
    prices[t] = 5000'i64 + int64(t) * 2500'i64

  # Simulate 720 trading days of buys, sells, partial lot splits, and tax-loss harvesting
  for day in 1 .. 720:
    for t in 0 ..< NUM_TICKERS:
      if (day + t) mod 3 != 0: continue
      let pctDelta = int64(splitmix64(rng) mod 701'u64) - 340'i64 # [-3.4%, +3.6%]
      prices[t] = max(500'i64, prices[t] + (prices[t] * pctDelta) div 10000'i64)

      let r = splitmix64(rng) mod 100'u64
      if holdings[t] < 400 or r < 56'u64:
        let qty = int64(25'u64 + (splitmix64(rng) mod 175'u64))
        ledger.processBuy(TradeEvent(
          ticker: t, day: day, kind: tkBuy, qty: qty, priceCents: prices[t]
        ))
        holdings[t] += qty
      elif holdings[t] > 20:
        let maxSell = min(holdings[t], 220'i64)
        let qty = max(10'i64, int64(splitmix64(rng) mod uint64(maxSell)) + 1'i64)
        var specId = 0'u32
        if meth == mmSpecId and ledger.lots[t].len > 0:
          let pick = int(splitmix64(rng) mod uint64(ledger.lots[t].len))
          specId = ledger.lots[t][pick].lotId
        ledger.processSell(TradeEvent(
          ticker: t, day: day, kind: tkSell, qty: qty, priceCents: prices[t], specLotId: specId
        ), meth)
        holdings[t] -= qty

  let sum = ledger.summarizeLedger()
  # Exact cost-basis conservation law across all splits, wash-sale deferrals, and holdings:
  if (sum.openBasisCents + sum.realizedBasisCents - sum.disallowedLossCents) != sum.totalBuyCostCents:
    return false

  h = fnv64(h, uint64(sum.shortTermGainCents))
  h = fnv64(h, uint64(sum.longTermGainCents))
  h = fnv64(h, uint64(sum.disallowedLossCents))
  h = fnv64(h, uint64(sum.washEventCount))
  h = fnv64(h, uint64(sum.totalMatches))
  h = fnv64(h, uint64(sum.openBasisCents))
  h = fnv64(h, uint64(sum.realizedBasisCents))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  if not verifyWashSaleKat():
    return 0xDEAD0001'u64

  var h = 14695981039346656037'u64
  let methods = [mmFifo, mmLifo, mmHifo, mmSpecId]
  for i, m in methods:
    if not runPortfolioSimulation(m, 0x202612180400'u64 + uint64(i) * 997'u64, h):
      return 0xDEAD0002'u64 + uint64(i)

  h
