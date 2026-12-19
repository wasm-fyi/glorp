{.push checks: off.}

import std/deques

type
  MatchMethod* = enum
    mmFifo
    mmLifo
    mmHifo
    mmSpecId

  TradeKind* = enum
    tkBuy
    tkSell

  TradeEvent* = object
    ticker*: int
    day*: int
    kind*: TradeKind
    qty*: int64           # whole shares (> 0)
    priceCents*: int64    # execution price per share in cents
    specLotId*: uint32    # used when mmSpecId is active (0 = fallback FIFO)

  TaxLot* = object
    lotId*: uint32
    ticker*: int
    acqDay*: int
    origQty*: int64
    openQty*: int64
    unitCostCents*: int64       # original unit purchase price
    basisAdjCents*: int64       # cumulative wash-sale disallowed loss added to this lot
    holdingAdjDays*: int        # tacked holding period from wash-sold lot
    washUsedQty*: int64         # shares already designated as replacement for a prior wash sale

  ClosedMatch* = object
    sellDay*: int
    ticker*: int
    lotId*: uint32
    qty*: int64
    proceedsCents*: int64
    costBasisCents*: int64
    gainLossCents*: int64
    disallowedLossCents*: int64
    isLongTerm*: bool
    holdingDays*: int

  TaxSummary* = object
    shortTermGainCents*: int64
    longTermGainCents*: int64
    disallowedLossCents*: int64
    washEventCount*: uint32
    totalMatches*: uint32
    openBasisCents*: int64
    realizedBasisCents*: int64
    totalBuyCostCents*: int64

const
  NUM_TICKERS* = 8

type
  TaxLedger* = object
    lots*: array[NUM_TICKERS, Deque[TaxLot]]
    pendingSells*: seq[ClosedMatch]
    matches*: seq[ClosedMatch]
    nextLotId*: uint32
    totalBuyCost*: int64
    disallowedTotal*: int64
    washEvents*: uint32

proc initTaxLedger*(): TaxLedger =
  for t in 0 ..< NUM_TICKERS:
    result.lots[t] = initDeque[TaxLot](32)
  result.pendingSells = @[]
  result.matches = @[]
  result.nextLotId = 1'u32

proc propShare(totalAmt, partQty, fullQty: int64): int64 {.inline.} =
  if partQty >= fullQty: return totalAmt
  (totalAmt * partQty) div fullQty

proc lotTotalBasis(lot: TaxLot; qty: int64): int64 {.inline.} =
  let base = qty * lot.unitCostCents
  if lot.basisAdjCents == 0:
    return base
  base + propShare(lot.basisAdjCents, qty, lot.openQty)

proc consumeLotFromDeque(q: var Deque[TaxLot]; idx: int; takeQty: int64): TaxLot =
  ## Splits or pops lot at deque index `idx`, returning the consumed slice.
  let lot = q[idx]
  if takeQty >= lot.openQty:
    result = lot
    # Remove element at idx preserving order
    if idx == 0:
      discard q.popFirst()
    elif idx == q.len - 1:
      discard q.popLast()
    else:
      for k in idx ..< q.len - 1:
        q[k] = q[k + 1]
      discard q.popLast()
  else:
    let takenAdj = propShare(lot.basisAdjCents, takeQty, lot.openQty)
    let takenWash = if lot.washUsedQty > 0: min(lot.washUsedQty, takeQty) else: 0'i64
    result = lot
    result.openQty = takeQty
    result.basisAdjCents = takenAdj
    result.washUsedQty = takenWash

    var rem = lot
    rem.openQty -= takeQty
    rem.basisAdjCents -= takenAdj
    rem.washUsedQty -= takenWash
    q[idx] = rem

proc selectLotIndex(q: Deque[TaxLot]; meth: MatchMethod; specId: uint32): int =
  if q.len == 0: return -1
  case meth
  of mmFifo:
    return 0
  of mmLifo:
    return q.len - 1
  of mmHifo:
    var bestIdx = 0
    var bestUnit = q[0].unitCostCents + (if q[0].openQty > 0: q[0].basisAdjCents div q[0].openQty else: 0'i64)
    for i in 1 ..< q.len:
      let u = q[i].unitCostCents + (if q[i].openQty > 0: q[i].basisAdjCents div q[i].openQty else: 0'i64)
      if u > bestUnit:
        bestUnit = u
        bestIdx = i
    return bestIdx
  of mmSpecId:
    if specId != 0'u32:
      for i in 0 ..< q.len:
        if q[i].lotId == specId:
          return i
    return 0

proc tryApplyWashToOpenLots(ledger: var TaxLedger; ticker, sellDay, soldHoldingDays: int; lossToDefer: var int64; remLossQty: var int64) =
  ## Scans open buy lots within [-30, +30] days of `sellDay` in chronological order.
  if remLossQty <= 0 or lossToDefer <= 0: return
  var q = addr ledger.lots[ticker]
  for i in 0 ..< q[].len:
    if remLossQty <= 0 or lossToDefer <= 0: break
    let lot = q[][i]
    let diff = lot.acqDay - sellDay
    if diff < -30 or diff > 30:
      continue
    # A lot cannot replace itself (already popped before wash check) and cannot double-absorb replacement shares
    let availRep = lot.openQty - lot.washUsedQty
    if availRep <= 0:
      continue
    let matchedRep = min(remLossQty, availRep)
    let deferAmt = propShare(lossToDefer, matchedRep, remLossQty)

    q[][i].basisAdjCents += deferAmt
    q[][i].holdingAdjDays = max(q[][i].holdingAdjDays, soldHoldingDays)
    q[][i].washUsedQty += matchedRep

    lossToDefer -= deferAmt
    remLossQty -= matchedRep
    ledger.disallowedTotal += deferAmt
    ledger.washEvents += 1'u32

proc processBuy*(ledger: var TaxLedger; ev: TradeEvent) =
  let cost = ev.qty * ev.priceCents
  ledger.totalBuyCost += cost
  var newLot = TaxLot(
    lotId: ledger.nextLotId,
    ticker: ev.ticker,
    acqDay: ev.day,
    origQty: ev.qty,
    openQty: ev.qty,
    unitCostCents: ev.priceCents,
    basisAdjCents: 0'i64,
    holdingAdjDays: 0,
    washUsedQty: 0'i64
  )
  ledger.nextLotId += 1'u32
  ledger.lots[ev.ticker].addLast(newLot)

  # Check if this buy falls within +30 days of any prior unabsorbed loss sale (forward wash window)
  for mIdx in 0 ..< ledger.matches.len:
    var m = addr ledger.matches[mIdx]
    if m[].ticker != ev.ticker: continue
    if ev.day - m[].sellDay > 30 or ev.day < m[].sellDay: continue
    if m[].gainLossCents >= 0: continue # already net >= 0 or fully deferred
    let unabsorbedLoss = -m[].gainLossCents
    let q = addr ledger.lots[ev.ticker]
    let lastIdx = q[].len - 1
    let avail = q[][lastIdx].openQty - q[][lastIdx].washUsedQty
    if avail <= 0: break
    let repQty = min(m[].qty, avail)
    let deferAmt = propShare(unabsorbedLoss, repQty, m[].qty)
    q[][lastIdx].basisAdjCents += deferAmt
    q[][lastIdx].holdingAdjDays = max(q[][lastIdx].holdingAdjDays, m[].holdingDays)
    q[][lastIdx].washUsedQty += repQty

    m[].disallowedLossCents += deferAmt
    m[].gainLossCents += deferAmt
    ledger.disallowedTotal += deferAmt
    ledger.washEvents += 1'u32

proc processSell*(ledger: var TaxLedger; ev: TradeEvent; meth: MatchMethod) =
  var remSell = ev.qty
  while remSell > 0 and ledger.lots[ev.ticker].len > 0:
    let idx = selectLotIndex(ledger.lots[ev.ticker], meth, ev.specLotId)
    if idx < 0: break
    let avail = ledger.lots[ev.ticker][idx].openQty
    let take = min(remSell, avail)
    let consumed = consumeLotFromDeque(ledger.lots[ev.ticker], idx, take)

    let proceeds = take * ev.priceCents
    let basis = lotTotalBasis(consumed, take)
    var gain = proceeds - basis
    let holdDays = (ev.day - consumed.acqDay) + consumed.holdingAdjDays
    let isLong = holdDays > 365

    var disallowed = 0'i64
    if gain < 0:
      var lossLeft = -gain
      var lossQty = take
      tryApplyWashToOpenLots(ledger, ev.ticker, ev.day, holdDays, lossLeft, lossQty)
      disallowed = (-gain) - lossLeft
      gain += disallowed

    ledger.matches.add(ClosedMatch(
      sellDay: ev.day,
      ticker: ev.ticker,
      lotId: consumed.lotId,
      qty: take,
      proceedsCents: proceeds,
      costBasisCents: basis,
      gainLossCents: gain,
      disallowedLossCents: disallowed,
      isLongTerm: isLong,
      holdingDays: holdDays
    ))
    remSell -= take

proc summarizeLedger*(ledger: TaxLedger): TaxSummary =
  result.disallowedLossCents = ledger.disallowedTotal
  result.washEventCount = ledger.washEvents
  result.totalMatches = uint32(ledger.matches.len)
  result.totalBuyCostCents = ledger.totalBuyCost
  for m in ledger.matches:
    result.realizedBasisCents += m.costBasisCents
    if m.isLongTerm:
      result.longTermGainCents += m.gainLossCents
    else:
      result.shortTermGainCents += m.gainLossCents
  for t in 0 ..< NUM_TICKERS:
    for lot in ledger.lots[t]:
      result.openBasisCents += lot.openQty * lot.unitCostCents + lot.basisAdjCents
