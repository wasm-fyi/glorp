## FX ECN Last-Look Sweep Dispatcher & Slippage Analytics

import types, lp_throttler

proc executeTailSweep*(
  rungs: ptr BookRung;
  numRungs: int32;
  lps: ptr LpRiskView;
  numLps: int32;
  isBuy: int32;
  targetQty: float64;
  limitPrice: float64;
  pipSize: float64;
  midAtSubmit: float64;
  futureMidDriftPerMs: float64
): SweepResult {.importc: "execute_tail_sweep", header: "sweep_tail.h".}

proc quantizePipSat*(val: float64; scale: float64): int32 {.importc: "quantize_pip_sat", header: "sweep_tail.h".}

proc runClientSweep*(
  cfgs: array[NumLps, LpConfig];
  slots: array[NumPairs, array[NumLps, LpQuoteSlot]];
  risk: var array[NumLps, LpRiskView];
  pairIdx: int;
  pairSpec: PairSpec;
  nowUs: uint64;
  midAtSubmit: float64;
  driftPerMs: float64;
  isBuy: bool;
  orderQty: float64;
  stats: var EcnStats
): tuple[vwap: float64, filled: float64] =
  var ladder: array[MaxSideRungs, BookRung]
  let (count, bestEff) = buildEffectiveLadder(
    cfgs, slots, risk, pairIdx, nowUs, pairSpec.pipSize, isBuy, ladder
  )
  if count <= 0:
    return (0.0, 0.0)

  let limitPrice = if isBuy:
    bestEff + 6.0 * pairSpec.pipSize
  else:
    bestEff - 6.0 * pairSpec.pipSize

  let res = executeTailSweep(
    addr ladder[0],
    count,
    addr risk[0],
    int32(NumLps),
    if isBuy: 1'i32 else: 0'i32,
    orderQty,
    limitPrice,
    pairSpec.pipSize,
    midAtSubmit,
    driftPerMs
  )

  stats.totalSweeps += 1'u64
  stats.totalFills += uint64(res.fills)
  stats.totalRejects += uint64(res.rejects)
  stats.totalHoldUs += res.totalHoldUs
  stats.totalFilledNotional += res.totalNotional

  if res.filledQty > 1.0e-6:
    let vwap = res.totalNotional / res.filledQty
    let shortfallPips = if isBuy:
      (vwap - midAtSubmit) / pairSpec.pipSize
    else:
      (midAtSubmit - vwap) / pairSpec.pipSize
    stats.totalShortfallPips += shortfallPips
    return (vwap, res.filledQty)
  (0.0, 0.0)
