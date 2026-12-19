import {
  MAX_TRADERS,
  F32_SIZE_PTR,
  F32_ENTRY_PTR,
  F32_COLLAT_PTR,
  F32_EQUITY_PTR,
  F32_LEVERAGE_PTR,
  F32_ADL_SCORE_PTR,
  POS_SIZE_PTR,
  POS_NOTIONAL_PTR,
  POS_COLLATERAL_PTR,
  POS_ACTIVE_PTR,
} from "./arena";

/**
 * Syncs f64 position state into packed f32 arrays and computes vectorized
 * equity, effective leverage, ADL score, and maintenance-margin breach counts
 * using Wasm 3.0 relaxed-SIMD intrinsics.
 */
export function simdEvaluateAllPositions(
  markPrice: f64,
  maintRatio: f32
): i32 {
  for (let i: i32 = 0; i < MAX_TRADERS; i++) {
    const active = load<i32>(POS_ACTIVE_PTR + <usize>(i << 2));
    if (active != 0) {
      store<f32>(F32_SIZE_PTR + <usize>(i << 2), <f32>load<f64>(POS_SIZE_PTR + <usize>(i << 3)));
      store<f32>(F32_ENTRY_PTR + <usize>(i << 2), <f32>load<f64>(POS_NOTIONAL_PTR + <usize>(i << 3)));
      store<f32>(F32_COLLAT_PTR + <usize>(i << 2), <f32>load<f64>(POS_COLLATERAL_PTR + <usize>(i << 3)));
    } else {
      store<f32>(F32_SIZE_PTR + <usize>(i << 2), 0.0);
      store<f32>(F32_ENTRY_PTR + <usize>(i << 2), 0.0);
      store<f32>(F32_COLLAT_PTR + <usize>(i << 2), 0.0);
    }
  }

  const vMark = f32x4.splat(<f32>markPrice);
  const vMaint = f32x4.splat(maintRatio);
  const vEps = f32x4.splat(<f32>1.0);
  const vNegOne = f32x4.splat(<f32>-1.0);
  const vZero = f32x4.splat(<f32>0.0);
  const vOneI = i32x4.splat(1);
  const vZeroI = i32x4.splat(0);

  let vBreaches = i32x4.splat(0);

  for (let i: i32 = 0; i < MAX_TRADERS; i += 4) {
    const off = <usize>(i << 2);
    const sz = v128.load(F32_SIZE_PTR + off);
    const entry = v128.load(F32_ENTRY_PTR + off);
    const collat = v128.load(F32_COLLAT_PTR + off);
    const activeMask = i32x4.ne(v128.load(POS_ACTIVE_PTR + off), vZeroI);

    // Unrealized PnL = sz * mark - entry; Equity = collat + sz*mark - entry
    const colMinusEntry = f32x4.sub(collat, entry);
    const equity = f32x4.relaxed_madd(sz, vMark, colMinusEntry);
    v128.store(F32_EQUITY_PTR + off, equity);

    // Absolute notional = abs(sz) * mark
    const absNotional = f32x4.mul(f32x4.abs(sz), vMark);
    const safeEq = f32x4.relaxed_max(equity, vEps);
    const leverage = f32x4.div(absNotional, safeEq);
    v128.store(F32_LEVERAGE_PTR + off, leverage);

    // ADL score = max(0, pnl / max(collat, 1)) * leverage
    const pnl = f32x4.relaxed_madd(sz, vMark, f32x4.mul(entry, vNegOne));
    const pnlPct = f32x4.div(f32x4.relaxed_max(pnl, vZero), f32x4.relaxed_max(collat, vEps));
    const adlScore = f32x4.mul(pnlPct, leverage);
    v128.store(F32_ADL_SCORE_PTR + off, adlScore);

    // Check equity < absNotional * maintRatio for active positions
    const reqMaint = f32x4.mul(absNotional, vMaint);
    const underMask = v128.and(activeMask, f32x4.lt(equity, reqMaint));
    const hit = i32x4.relaxed_laneselect(vOneI, vZeroI, underMask);
    vBreaches = i32x4.add(vBreaches, hit);
  }

  return (
    i32x4.extract_lane(vBreaches, 0) +
    i32x4.extract_lane(vBreaches, 1) +
    i32x4.extract_lane(vBreaches, 2) +
    i32x4.extract_lane(vBreaches, 3)
  );
}
