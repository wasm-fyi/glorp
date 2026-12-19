import treasury_types

proc zba_guard_sweep*(amt: int64, cap: int64, restricted: int32): int64 {.importc, cdecl.}
proc zba_fx_net_and_tax*(amt: int64, fx_ppm: int64, wht_bps: int64): int64 {.importc, cdecl.}

const
  FX_TO_EUR_PPM*: array[Currency, int64] = [
    1_000_000'i64, # EUR
      921_500'i64, # USD -> EUR
    1_168_200'i64, # GBP -> EUR
      625_000'i64, # JPY (scaled 100x minor unit for precision)
    1_048_800'i64  # CHF -> EUR
  ]
  FX_SPREAD_BPS*: array[Currency, int64] = [0'i64, 4'i64, 5'i64, 8'i64, 5'i64]

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc buildCorporateTree*(dayIdx: int32): seq[BankAccount] =
  var rng = 0x5452454153555259'u64 + uint64(dayIdx) * 104729'u64
  result = newSeq[BankAccount](32)

  # 0: Global Master Euro Header (EMEA ZBA Tree Root)
  # 1: Americas Master USD Header (NA + LATAM ZBA Tree Root)
  # 2: EMEA Regional Sub-Header (parent 0)
  # 3: APAC Regional Sub-Header (parent 0)
  # 4: LATAM Regional Sub-Header (parent 1)
  # 5..21: 17 Operating ZBA Subsidiary Accounts
  # 22..31: 10 Multi-Currency Notional Pool Accounts (EUR, USD, GBP, JPY, CHF)
  for i in 0 ..< 32:
    var acc: BankAccount
    acc.id = int32(i)
    acc.children = @[]
    acc.icLoanBalanceCents = 0'i64
    if i == 0:
      acc.parentId = -1
      acc.region = regEMEA
      acc.ccy = ccyEUR
      acc.isHeader = true
      acc.balanceCents = 12_500_000'i64
      acc.creditRateBps = 315
      acc.debitRateBps = 540
    elif i == 1:
      acc.parentId = -1
      acc.region = regNA
      acc.ccy = ccyUSD
      acc.isHeader = true
      acc.balanceCents = 9_800_000'i64
      acc.creditRateBps = 465
      acc.debitRateBps = 690
    elif i == 2:
      acc.parentId = 0
      acc.region = regEMEA
      acc.ccy = ccyEUR
      acc.isHeader = true
      acc.balanceCents = 2_400_000'i64
      acc.creditRateBps = 310
      acc.debitRateBps = 540
    elif i == 3:
      acc.parentId = 0
      acc.region = regAPAC
      acc.ccy = ccyJPY
      acc.isHeader = true
      acc.restrictedRepat = true
      acc.dailySweepCapCents = 18_000_000'i64
      acc.balanceCents = 4_100_000'i64
      acc.creditRateBps = 45
      acc.debitRateBps = 280
      acc.whtBps = 100
    elif i == 4:
      acc.parentId = 1
      acc.region = regLATAM
      acc.ccy = ccyUSD
      acc.isHeader = true
      acc.restrictedRepat = true
      acc.dailySweepCapCents = 12_000_000'i64
      acc.balanceCents = -1_500_000'i64
      acc.creditRateBps = 420
      acc.debitRateBps = 790
      acc.whtBps = 150
    elif i < 22:
      # Operating ZBA accounts
      let r = splitmix64(rng)
      if i < 11:
        acc.parentId = 2
        acc.region = regEMEA
        acc.ccy = if (i mod 3) == 0: ccyGBP else: ccyEUR
        acc.creditRateBps = 285
        acc.debitRateBps = 595
      elif i < 15:
        acc.parentId = 3
        acc.region = regAPAC
        acc.ccy = ccyJPY
        acc.restrictedRepat = (i mod 2 == 0)
        acc.dailySweepCapCents = 9_500_000'i64
        acc.creditRateBps = 35
        acc.debitRateBps = 295
        acc.whtBps = 100
      elif i < 19:
        acc.parentId = 1
        acc.region = regNA
        acc.ccy = ccyUSD
        acc.creditRateBps = 445
        acc.debitRateBps = 710
      else:
        acc.parentId = 4
        acc.region = regLATAM
        acc.ccy = ccyUSD
        acc.restrictedRepat = true
        acc.dailySweepCapCents = 8_000_000'i64
        acc.creditRateBps = 380
        acc.debitRateBps = 850
        acc.whtBps = 150
      let signedSwing = int64(r mod 32_000_000'u64) - 11_000_000'i64
      acc.balanceCents = signedSwing
      acc.targetPegCents = if (i mod 4 == 0): 500_000'i64 else: 0'i64
    else:
      # Notional Pool accounts (22..31)
      let r = splitmix64(rng)
      acc.parentId = -1
      acc.isNotionalPool = true
      acc.ccy = Currency(i mod 5)
      acc.region = Region(i mod 4)
      let swing = int64(r mod 45_000_000'u64) - 18_500_000'i64
      acc.balanceCents = swing
      acc.creditRateBps = 275 + int32(i mod 5) * 35
      acc.debitRateBps = 620 + int32(i mod 5) * 45
    result[i] = acc

  # Populate children adjacency
  for i in 0 ..< 32:
    let p = result[i].parentId
    if p >= 0:
      result[p].children.add(int32(i))

proc sweepDfs(
  nodeId: int32,
  accounts: var seq[BankAccount],
  transfers: var seq[SweepTransfer]
) =
  # Post-order traversal: sweep children first into this node
  for k in 0 ..< accounts[nodeId].children.len:
    let childId = accounts[nodeId].children[k]
    sweepDfs(childId, accounts, transfers)

  let parentId = accounts[nodeId].parentId
  if parentId < 0:
    return

  let desiredSweep = accounts[nodeId].balanceCents - accounts[nodeId].targetPegCents
  if desiredSweep == 0'i64:
    return

  let restrFlag: int32 = if accounts[nodeId].restrictedRepat: 1 else: 0
  let settledLocal = zba_guard_sweep(desiredSweep, accounts[nodeId].dailySweepCapCents, restrFlag)
  let wasCapped = (settledLocal != desiredSweep)

  # Convert local sweep to parent's currency via FX + WHT multivalue helper
  let srcCcy = accounts[nodeId].ccy
  let dstCcy = accounts[parentId].ccy
  var eurEquiv = zba_fx_net_and_tax(settledLocal, FX_TO_EUR_PPM[srcCcy], int64(accounts[nodeId].whtBps))
  if srcCcy != dstCcy:
    let spread = (abs(eurEquiv) * FX_SPREAD_BPS[srcCcy]) div 10_000'i64
    eurEquiv -= spread

  let dstEquiv = (eurEquiv * 1_000_000'i64) div FX_TO_EUR_PPM[dstCcy]

  accounts[nodeId].balanceCents -= settledLocal
  accounts[nodeId].icLoanBalanceCents += settledLocal
  accounts[parentId].balanceCents += dstEquiv
  accounts[parentId].icLoanBalanceCents -= dstEquiv

  transfers.add(SweepTransfer(
    fromId: nodeId,
    toId: parentId,
    localSweepCents: settledLocal,
    eurSettledCents: eurEquiv,
    wasCapped: wasCapped
  ))

proc optimizeNotionalPool(accounts: seq[BankAccount]): PoolResult =
  var poolIds: seq[int32] = @[]
  for i in 0 ..< accounts.len:
    if accounts[i].isNotionalPool:
      poolIds.add(int32(i))

  let n = poolIds.len
  var eurBals = newSeq[float64](n)
  var standaloneInterest = newSeq[float64](n)
  var grossStandalone = 0.0
  var netEurCents = 0'i64
  var posSum = 0.0
  var negSum = 0.0

  for idx in 0 ..< n:
    let acc = accounts[poolIds[idx]]
    let cEurCents = (acc.balanceCents * FX_TO_EUR_PPM[acc.ccy]) div 1_000_000'i64
    netEurCents += cEurCents
    let eurVal = float64(cEurCents) / 100.0
    eurBals[idx] = eurVal
    let rate = if eurVal >= 0.0:
      float64(acc.creditRateBps) * 1.0e-4
    else:
      float64(acc.debitRateBps) * 1.0e-4
    let daily = (eurVal * rate) / 365.0
    standaloneInterest[idx] = daily
    grossStandalone += daily
    if eurVal > 0.0:
      posSum += eurVal
    else:
      negSum += (-eurVal)

  # Master notional pool rate: 3.15% credit on net surplus, 4.45% debit on net deficit
  let netEur = float64(netEurCents) / 100.0
  let poolRate = if netEur >= 0.0: 0.0315 else: 0.0445
  let pooledDaily = (netEur * poolRate) / 365.0
  let savings = pooledDaily - grossStandalone

  # Allocate pooling interest savings 50/50 between positive liquidity providers & borrowers
  var benefits = newSeq[float64](n)
  for idx in 0 ..< n:
    if savings > 0.0:
      if eurBals[idx] > 0.0 and posSum > 0.0:
        benefits[idx] = 0.5 * savings * (eurBals[idx] / posSum)
      elif eurBals[idx] < 0.0 and negSum > 0.0:
        benefits[idx] = 0.5 * savings * ((-eurBals[idx]) / negSum)
      else:
        benefits[idx] = 0.0
    else:
      benefits[idx] = 0.0

  PoolResult(
    grossStandaloneInterestEur: grossStandalone,
    pooledInterestEur: pooledDaily,
    dailyInterestSavingsEur: savings,
    netPoolBalanceEurCents: netEurCents,
    participantBenefitsEur: benefits
  )

proc runTreasuryDay*(dayIdx: int32): TreasurySummary =
  var accounts = buildCorporateTree(dayIdx)
  var transfers: seq[SweepTransfer] = @[]

  # Sweep both physical ZBA master trees (0 = EMEA/APAC, 1 = NA/LATAM)
  sweepDfs(0, accounts, transfers)
  sweepDfs(1, accounts, transfers)

  var totSwept = 0'i64
  var totIc = 0'i64
  var capCnt: int32 = 0
  for t in transfers:
    totSwept += abs(t.eurSettledCents)
    if t.wasCapped:
      capCnt += 1
  for acc in accounts:
    totIc += abs(acc.icLoanBalanceCents)

  let poolRes = optimizeNotionalPool(accounts)
  let masters = @[accounts[0].balanceCents, accounts[1].balanceCents,
                  accounts[2].balanceCents, accounts[3].balanceCents, accounts[4].balanceCents]

  TreasurySummary(
    totalSweptEurCents: totSwept,
    totalIcVolumeCents: totIc,
    cappedCount: capCnt,
    transferCount: int32(transfers.len),
    poolResult: poolRes,
    masterClosingCents: masters
  )
