## FX ECN Liquidity Provider, Ladder, and Last-Look Telemetry Types

const
  NumPairs* = 6
  NumLps* = 12
  RungsPerLp* = 3
  MaxSideRungs* = NumLps * RungsPerLp

type
  PairSpec* = object
    pipSize*: float64
    baseMid*: float64
    tickSize*: float64
    volBps*: float64

  LpConfig* = object
    lpId*: int32
    holdWindowUs*: uint64
    minQuoteIntervalUs*: uint64
    staleTtlUs*: uint64
    tolerancePips*: float64
    asymmetricLl*: bool
    creditLimit*: float64
    baseSpreadPips*: float64
    bucketTokens*: float64
    bucketCapacity*: float64
    tokenRefillPerUs*: float64
    lastQuoteTsUs*: uint64
    throttledCount*: uint64
    acceptedQuoteCount*: uint64

  LpQuoteSlot* = object
    active*: bool
    quoteTsUs*: uint64
    bidPrices*: array[RungsPerLp, float64]
    bidSizes*: array[RungsPerLp, float64]
    askPrices*: array[RungsPerLp, float64]
    askSizes*: array[RungsPerLp, float64]

  BookRung* {.importc: "BookRung", header: "sweep_tail.h".} = object
    lpId* {.importc: "lp_id".}: int32
    rungIdx* {.importc: "rung_idx".}: int32
    rawPrice* {.importc: "raw_price".}: float64
    effPrice* {.importc: "eff_price".}: float64
    availQty* {.importc: "avail_qty".}: float64
    quoteTsUs* {.importc: "quote_ts_us".}: uint64

  LpRiskView* {.importc: "LpRiskView", header: "sweep_tail.h".} = object
    lpId* {.importc: "lp_id".}: int32
    holdWindowUs* {.importc: "hold_window_us".}: uint64
    tolerancePips* {.importc: "tolerance_pips".}: float64
    rejectEwma* {.importc: "reject_ewma".}: float64
    skewPenaltyPips* {.importc: "skew_penalty_pips".}: float64
    creditRemaining* {.importc: "credit_remaining".}: float64
    asymmetricLl* {.importc: "asymmetric_ll".}: uint8
    pad* {.importc: "pad".}: array[7, uint8]

  SweepResult* {.importc: "SweepResult", header: "sweep_tail.h".} = object
    filledQty* {.importc: "filled_qty".}: float64
    totalNotional* {.importc: "total_notional".}: float64
    totalHoldUs* {.importc: "total_hold_us".}: int64
    fills* {.importc: "fills".}: int32
    rejects* {.importc: "rejects".}: int32

  EcnStats* = object
    totalQuotesIn*: uint64
    totalThrottled*: uint64
    totalSweeps*: uint64
    totalFills*: uint64
    totalRejects*: uint64
    totalHoldUs*: int64
    totalFilledNotional*: float64
    totalShortfallPips*: float64

proc initPairs*(): array[NumPairs, PairSpec] =
  result[0] = PairSpec(pipSize: 0.0001, baseMid: 1.0845, tickSize: 0.00001, volBps: 4.5) # EURUSD
  result[1] = PairSpec(pipSize: 0.01,   baseMid: 152.35, tickSize: 0.001,   volBps: 6.2) # USDJPY
  result[2] = PairSpec(pipSize: 0.0001, baseMid: 1.2710, tickSize: 0.00001, volBps: 5.4) # GBPUSD
  result[3] = PairSpec(pipSize: 0.0001, baseMid: 0.6540, tickSize: 0.00001, volBps: 6.8) # AUDUSD
  result[4] = PairSpec(pipSize: 0.0001, baseMid: 0.8825, tickSize: 0.00001, volBps: 4.9) # USDCHF
  result[5] = PairSpec(pipSize: 0.0001, baseMid: 0.8532, tickSize: 0.00001, volBps: 3.8) # EURGBP

proc initLpConfigs*(cfgs: var array[NumLps, LpConfig]; risk: var array[NumLps, LpRiskView]) =
  let holds: array[NumLps, uint64] = [
    0'u64, 0'u64, 15000'u64, 25000'u64, 35000'u64, 50000'u64,
    75000'u64, 95000'u64, 120000'u64, 150000'u64, 180000'u64, 200000'u64
  ]
  let intervals: array[NumLps, uint64] = [
    200'u64, 250'u64, 400'u64, 500'u64, 600'u64, 800'u64,
    1000'u64, 1200'u64, 1500'u64, 1800'u64, 2000'u64, 2500'u64
  ]
  let tolerances: array[NumLps, float64] = [
    99.0, 99.0, 0.45, 0.35, 0.30, 0.25,
    0.22, 0.18, 0.15, 0.12, 0.10, 0.08
  ]
  let spreads: array[NumLps, float64] = [
    0.55, 0.62, 0.42, 0.36, 0.31, 0.28,
    0.24, 0.20, 0.18, 0.16, 0.15, 0.14
  ]

  for i in 0 ..< NumLps:
    let cap = 6.0 + float64(i mod 4) * 2.0
    let credit = 80_000_000.0 + float64(i mod 5) * 25_000_000.0
    cfgs[i] = LpConfig(
      lpId: int32(i),
      holdWindowUs: holds[i],
      minQuoteIntervalUs: intervals[i],
      staleTtlUs: 1_500_000'u64,
      tolerancePips: tolerances[i],
      asymmetricLl: (i mod 3 != 0),
      creditLimit: credit,
      baseSpreadPips: spreads[i],
      bucketTokens: cap,
      bucketCapacity: cap,
      tokenRefillPerUs: 1.0 / float64(intervals[i]),
      lastQuoteTsUs: 0'u64,
      throttledCount: 0'u64,
      acceptedQuoteCount: 0'u64
    )
    risk[i] = LpRiskView(
      lpId: int32(i),
      holdWindowUs: holds[i],
      tolerancePips: tolerances[i],
      rejectEwma: 0.02 * float64(i mod 4),
      skewPenaltyPips: 0.03 * float64(i mod 4),
      creditRemaining: credit,
      asymmetricLl: if (i mod 3 != 0): 1'u8 else: 0'u8
    )
