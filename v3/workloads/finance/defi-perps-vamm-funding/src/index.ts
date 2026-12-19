import "./abort";
import {
  MAX_TRADERS,
  POS_SIZE_PTR,
  POS_NOTIONAL_PTR,
  POS_COLLATERAL_PTR,
  POS_ACTIVE_PTR,
  F32_EQUITY_PTR,
  resetArena,
} from "./arena";
import { VammState } from "./vamm";
import { simdEvaluateAllPositions } from "./simd_risk";
import { AdlMaxHeap } from "./adl_heap";

function fnvMix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function splitmix64(state: u64): u64 {
  let z = state + 0x9E3779B97F4A7C15;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

export function benchmark(): u64 {
  resetArena();
  const vamm = new VammState();
  const heap = new AdlMaxHeap();
  const maintRatio = vamm.maintRatio();
  const insFloor = vamm.insFloor();

  let rng: u64 = 0x517CC1B727220A95;
  let indexPrice: f64 = 3000.0;
  let h: u64 = 14695981039346656037;

  // Seed initial diverse leveraged trader cohort across 128 slots
  for (let t: i32 = 0; t < MAX_TRADERS; t++) {
    rng = splitmix64(rng);
    const side: f64 = (t & 1) == 0 ? 1.0 : -1.0;
    const baseSz = side * (2.0 + <f64>(rng % 14));
    const lev = 4.0 + <f64>((rng >> 8) % 14);
    const collat = Math.abs(baseSz) * indexPrice / lev;
    vamm.trade(t, baseSz, collat);
  }

  // Run 96 market epochs: volatile rally -> sharp flash crash -> recovery
  for (let epoch: i32 = 0; epoch < 96; epoch++) {
    // Realistic regime index-price path
    let ret: f64 = 0.0;
    if (epoch < 28) {
      ret = 0.0085;
    } else if (epoch < 52) {
      ret = -0.0165; // sharp drawdown triggering liquidations & ADL
    } else if (epoch < 74) {
      ret = 0.0140;  // violent short-squeeze
    } else {
      ret = -0.0035;
    }
    rng = splitmix64(rng);
    const noise = (<f64>(<i64>(rng % 101) - 50)) * 0.0002;
    indexPrice *= 1.0 + ret + noise;

    // 10 trader orders per epoch
    for (let k: i32 = 0; k < 10; k++) {
      rng = splitmix64(rng);
      const t = <i32>(rng % <u64>MAX_TRADERS);
      const dir: f64 = ((rng >> 10) & 1) == 0 ? 1.0 : -1.0;
      const sz = dir * (1.0 + <f64>((rng >> 16) % 8));
      const mp = vamm.markPrice();
      const col = Math.abs(sz) * mp / (5.0 + <f64>((rng >> 24) % 10));
      vamm.trade(t, sz, col);
    }

    const fundingRate = vamm.accrueFunding(indexPrice);
    const mp = vamm.markPrice();
    const breachCount = simdEvaluateAllPositions(mp, maintRatio);

    if (breachCount > 0) {
      for (let i: i32 = 0; i < MAX_TRADERS; i++) {
        const off4 = <usize>(i << 2);
        if (load<i32>(POS_ACTIVE_PTR + off4) == 0) continue;
        const off8 = <usize>(i << 3);
        const sz = load<f64>(POS_SIZE_PTR + off8);
        const eq = <f64>load<f32>(F32_EQUITY_PTR + off4);
        const reqMaint = Math.abs(sz) * mp * <f64>maintRatio;

        if (eq < reqMaint) {
          // Liquidate position
          vamm.liquidations += 1;
          const badDebt = eq < 0.0 ? -eq : 0.0;
          const liqFee = Math.max(0.0, eq) * 0.5;
          vamm.insuranceFund += liqFee - badDebt;

          if (badDebt > 0.0 && vamm.insuranceFund < insFloor) {
            // Trigger Auto-Deleveraging (ADL) via PnL * Leverage max-heap!
            heap.buildForSide(sz);
            let remToClose = Math.abs(sz);
            while (remToClose > 1e-4 && heap.size > 0) {
              const victim = heap.popTrader();
              if (victim < 0) break;
              const vOff8 = <usize>(victim << 3);
              const vSz = load<f64>(POS_SIZE_PTR + vOff8);
              const closeAmt = Math.min(remToClose, Math.abs(vSz));
              const signedClose = vSz > 0.0 ? -closeAmt : closeAmt;
              // Settle victim at bankruptcy mark price
              const vNotional = load<f64>(POS_NOTIONAL_PTR + vOff8);
              const frac = closeAmt / Math.abs(vSz);
              const closedNotional = vNotional * frac;
              const realized = -(closedNotional + signedClose * mp);
              store<f64>(POS_COLLATERAL_PTR + vOff8, load<f64>(POS_COLLATERAL_PTR + vOff8) + realized);
              store<f64>(POS_NOTIONAL_PTR + vOff8, vNotional - closedNotional);
              store<f64>(POS_SIZE_PTR + vOff8, vSz + signedClose);
              if (Math.abs(vSz + signedClose) < 1e-5) {
                store<i32>(POS_ACTIVE_PTR + <usize>(victim << 2), 0);
              }
              remToClose -= closeAmt;
              vamm.adlEvents += 1;
            }
          }

          // Close liquidated account on vAMM
          store<i32>(POS_ACTIVE_PTR + off4, 0);
          store<f64>(POS_SIZE_PTR + off8, 0.0);
          store<f64>(POS_NOTIONAL_PTR + off8, 0.0);
          store<f64>(POS_COLLATERAL_PTR + off8, 0.0);
          vamm.totalNetOpenBase -= sz;
        }
      }
    }

    h = fnvMix64(h, <u64>Math.round(mp * 100.0));
    h = fnvMix64(h, <u64>Math.round(fundingRate * 10000000.0));
    h = fnvMix64(h, <u64>Math.round(vamm.insuranceFund * 100.0));
    h = fnvMix64(h, <u64>breachCount);
  }

  h = fnvMix64(h, <u64>vamm.repegCount);
  h = fnvMix64(h, <u64>vamm.liquidations);
  h = fnvMix64(h, <u64>vamm.adlEvents);
  return h;
}
