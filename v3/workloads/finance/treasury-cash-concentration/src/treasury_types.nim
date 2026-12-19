type
  Currency* = enum
    ccyEUR = 0
    ccyUSD = 1
    ccyGBP = 2
    ccyJPY = 3
    ccyCHF = 4

  Region* = enum
    regEMEA = 0
    regNA   = 1
    regAPAC = 2
    regLATAM = 3

  BankAccount* = object
    id*: int32
    parentId*: int32          # -1 for root master headers
    region*: Region
    ccy*: Currency
    balanceCents*: int64      # Opening cash balance in local minor units (EUR cents equiv scale)
    targetPegCents*: int64    # Minimum residual cash peg (e.g. 0 for strict ZBA)
    dailySweepCapCents*: int64
    isHeader*: bool
    isNotionalPool*: bool
    restrictedRepat*: bool    # Cross-border regulatory repatriation limit
    creditRateBps*: int32     # Standalone deposit interest bps/yr
    debitRateBps*: int32      # Standalone overdraft interest bps/yr
    whtBps*: int32            # Cross-border withholding tax bps
    icLoanBalanceCents*: int64
    children*: seq[int32]

  SweepTransfer* = object
    fromId*: int32
    toId*: int32
    localSweepCents*: int64
    eurSettledCents*: int64
    wasCapped*: bool

  PoolResult* = object
    grossStandaloneInterestEur*: float64
    pooledInterestEur*: float64
    dailyInterestSavingsEur*: float64
    netPoolBalanceEurCents*: int64
    participantBenefitsEur*: seq[float64]

  TreasurySummary* = object
    totalSweptEurCents*: int64
    totalIcVolumeCents*: int64
    cappedCount*: int32
    transferCount*: int32
    poolResult*: PoolResult
    masterClosingCents*: seq[int64]
