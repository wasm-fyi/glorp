import {
  MAX_TRADERS,
  POS_SIZE_PTR,
  POS_NOTIONAL_PTR,
  POS_COLLATERAL_PTR,
  POS_LAST_FUND_PTR,
  POS_ACTIVE_PTR,
} from "./arena";

// @ts-ignore: linked from extconst_vamm.wat via wasm-merge
@external("extconst_vamm", "vamm_clamp_funding_bps_x100")
declare function vamm_clamp_funding_bps_x100(rawBpsX100: f64): i32;

// @ts-ignore: linked from extconst_vamm.wat via wasm-merge
@external("extconst_vamm", "vamm_maint_margin_bps")
declare function vamm_maint_margin_bps(): i32;

// @ts-ignore: linked from extconst_vamm.wat via wasm-merge
@external("extconst_vamm", "vamm_ins_floor")
declare function vamm_ins_floor(): i64;

export class VammState {
  baseReserve: f64 = 50000.0;
  quoteReserve: f64 = 150000000.0; // spot = 3000.0
  k: f64 = 50000.0 * 150000000.0;
  pegMultiplier: f64 = 1.0;
  twapMark: f64 = 3000.0;
  twapIndex: f64 = 3000.0;
  cumFundingLong: f64 = 0.0;  // cumulative quote paid per +1 base unit
  cumFundingShort: f64 = 0.0;
  insuranceFund: f64 = 1200000.0;
  totalNetOpenBase: f64 = 0.0;
  repegCount: i32 = 0;
  liquidations: i32 = 0;
  adlEvents: i32 = 0;

  markPrice(): f64 {
    return (this.quoteReserve / this.baseReserve) * this.pegMultiplier;
  }

  maintRatio(): f32 {
    return <f32>vamm_maint_margin_bps() / <f32>10000.0;
  }

  insFloor(): f64 {
    return <f64>vamm_ins_floor();
  }

  /**
   * Executes a perpetual swap on the constant-product vAMM (x * y = k)
   * with 10 bps taker fee split to the insurance fund.
   */
  trade(traderIdx: i32, deltaBase: f64, addCollateral: f64): void {
    const newBase = this.baseReserve - deltaBase;
    if (newBase <= 100.0) return;
    const newQuote = this.k / newBase;
    const deltaQuote = (newQuote - this.quoteReserve) * this.pegMultiplier;

    this.baseReserve = newBase;
    this.quoteReserve = newQuote;

    const fee = Math.abs(deltaQuote) * 0.0010;
    this.insuranceFund += fee * 0.5;

    const off8 = <usize>(traderIdx << 3);
    const off4 = <usize>(traderIdx << 2);
    const wasActive = load<i32>(POS_ACTIVE_PTR + off4);

    if (wasActive == 0) {
      store<i32>(POS_ACTIVE_PTR + off4, 1);
      store<f64>(POS_SIZE_PTR + off8, deltaBase);
      store<f64>(POS_NOTIONAL_PTR + off8, deltaQuote);
      store<f64>(POS_COLLATERAL_PTR + off8, addCollateral - fee);
      store<f64>(POS_LAST_FUND_PTR + off8, deltaBase >= 0.0 ? this.cumFundingLong : this.cumFundingShort);
      this.totalNetOpenBase += deltaBase;
    } else {
      const oldSz = load<f64>(POS_SIZE_PTR + off8);
      const oldNotional = load<f64>(POS_NOTIONAL_PTR + off8);
      let collat = load<f64>(POS_COLLATERAL_PTR + off8) + addCollateral - fee;

      // Settle accrued funding first
      const lastF = load<f64>(POS_LAST_FUND_PTR + off8);
      const curF = oldSz >= 0.0 ? this.cumFundingLong : this.cumFundingShort;
      collat -= oldSz * (curF - lastF);

      const newSz = oldSz + deltaBase;
      this.totalNetOpenBase += deltaBase;

      if (Math.abs(newSz) < 1e-6) {
        // Position closed cleanly
        const realizedPnl = -(oldNotional + deltaQuote);
        collat += realizedPnl;
        store<i32>(POS_ACTIVE_PTR + off4, 0);
        store<f64>(POS_SIZE_PTR + off8, 0.0);
        store<f64>(POS_NOTIONAL_PTR + off8, 0.0);
        store<f64>(POS_COLLATERAL_PTR + off8, Math.max(0.0, collat));
      } else {
        store<f64>(POS_SIZE_PTR + off8, newSz);
        store<f64>(POS_NOTIONAL_PTR + off8, oldNotional + deltaQuote);
        store<f64>(POS_COLLATERAL_PTR + off8, collat);
        store<f64>(POS_LAST_FUND_PTR + off8, newSz >= 0.0 ? this.cumFundingLong : this.cumFundingShort);
      }
    }
  }

  /**
   * Accrues 1-hour continuous funding rate from mark-vs-index TWAP premium,
   * clamped by the extended-const funding ceiling, and settles all open accounts.
   */
  accrueFunding(indexPrice: f64): f64 {
    const mp = this.markPrice();
    this.twapMark = 0.85 * this.twapMark + 0.15 * mp;
    this.twapIndex = 0.85 * this.twapIndex + 0.15 * indexPrice;

    const rawBpsX100 = ((this.twapMark - this.twapIndex) / Math.max(1.0, this.twapIndex)) * 10000.0 * 100.0 / 24.0;
    const clampedBpsX100 = vamm_clamp_funding_bps_x100(rawBpsX100);
    const rate = <f64>clampedBpsX100 / 1000000.0;
    const deltaF = rate * this.twapIndex;

    this.cumFundingLong += deltaF;
    this.cumFundingShort += deltaF;

    for (let i: i32 = 0; i < MAX_TRADERS; i++) {
      const off4 = <usize>(i << 2);
      if (load<i32>(POS_ACTIVE_PTR + off4) == 0) continue;
      const off8 = <usize>(i << 3);
      const sz = load<f64>(POS_SIZE_PTR + off8);
      const lastF = load<f64>(POS_LAST_FUND_PTR + off8);
      const curF = sz >= 0.0 ? this.cumFundingLong : this.cumFundingShort;
      const payment = sz * (curF - lastF);
      store<f64>(POS_COLLATERAL_PTR + off8, load<f64>(POS_COLLATERAL_PTR + off8) - payment);
      store<f64>(POS_LAST_FUND_PTR + off8, curF);
    }

    // Dynamic vAMM re-peg if mark diverges > 3.5% from index
    if (Math.abs(mp - indexPrice) / indexPrice > 0.035) {
      const targetRatio = indexPrice / (this.quoteReserve / this.baseReserve);
      const repegCost = Math.abs(this.totalNetOpenBase) * Math.abs(indexPrice - mp) * 0.25;
      if (this.insuranceFund > repegCost + this.insFloor() * 0.5) {
        this.pegMultiplier = targetRatio;
        this.insuranceFund -= repegCost;
        this.repegCount += 1;
      }
    }

    return rate;
  }
}
