import { evaluateBSM, bsPrice, bsDelta, bsGamma, bsVega, bsVolga } from "./bms";
import {
  solveImpliedVol,
  solvedVol,
  solvedResidual,
  solvedIters,
  solvedNewtonSteps,
  solvedBrentSteps,
  solvedStatus,
} from "./solver";

@inline
function fnvMixU64(h: u64, val: u64): u64 {
  h ^= val;
  h *= 1099511628211;
  return h;
}

@inline
function quantizeF64(x: f64, scale: f64): u64 {
  if (isNaN(x)) return 0xdeadbeefcafe;
  const scaled: f64 = x * scale;
  const rounded: i64 = scaled >= 0.0 ? <i64>(scaled + 0.5) : <i64>(scaled - 0.5);
  return <u64>rounded;
}

class SplitMix64 {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  @inline
  nextU64(): u64 {
    this.state += 0x9e3779b97f4a7c15;
    let z: u64 = this.state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
  }
  @inline
  nextUnit(): f64 {
    // Upper 53 bits mapped to [0, 1)
    const v: u64 = this.nextU64() >> 11;
    return <f64>v * 1.1102230246251565e-16;
  }
}

export function benchmark(): u64 {
  let rngState: u64 = 0x517cc1b727220a95;
  let hash: u64 = 14695981039346656037;

  let totalIters: u64 = 0;
  let totalNewton: u64 = 0;
  let totalBrent: u64 = 0;
  let convergedCount: u64 = 0;
  let maxVolErrBp: f64 = 0.0;
  let sumDelta: f64 = 0.0;
  let sumGamma: f64 = 0.0;
  let sumVega: f64 = 0.0;
  let sumVolga: f64 = 0.0;

  const NUM_OPTIONS: u32 = 2400;

  for (let i: u32 = 0; i < NUM_OPTIONS; i++) {
    // Advance deterministic SplitMix64 inline (zero object allocation)
    rngState += 0x9e3779b97f4a7c15;
    let z1: u64 = (rngState ^ (rngState >> 30)) * 0xbf58476d1ce4e5b9;
    z1 = (z1 ^ (z1 >> 27)) * 0x94d049bb133111eb;
    const u1: f64 = <f64>((z1 ^ (z1 >> 31)) >> 11) * 1.1102230246251565e-16;

    rngState += 0x9e3779b97f4a7c15;
    let z2: u64 = (rngState ^ (rngState >> 30)) * 0xbf58476d1ce4e5b9;
    z2 = (z2 ^ (z2 >> 27)) * 0x94d049bb133111eb;
    const u2: f64 = <f64>((z2 ^ (z2 >> 31)) >> 11) * 1.1102230246251565e-16;

    rngState += 0x9e3779b97f4a7c15;
    let z3: u64 = (rngState ^ (rngState >> 30)) * 0xbf58476d1ce4e5b9;
    z3 = (z3 ^ (z3 >> 27)) * 0x94d049bb133111eb;
    const u3: f64 = <f64>((z3 ^ (z3 >> 31)) >> 11) * 1.1102230246251565e-16;

    const isCall: bool = (i & 1) == 0;
    const spot: f64 = 100.0 * (0.5 + u1); // [50, 150]

    // Cover ATM, deep ITM, and deep OTM regimes across buckets
    const regime: u32 = i % 5;
    let moneyness: f64;
    if (regime == 0) {
      moneyness = 0.92 + 0.16 * u2; // near ATM
    } else if (regime == 1) {
      moneyness = 0.45 + 0.30 * u2; // deep ITM call / deep OTM put
    } else if (regime == 2) {
      moneyness = 1.35 + 0.75 * u2; // deep OTM call / deep ITM put
    } else if (regime == 3) {
      moneyness = 0.75 + 0.50 * u2; // broad wings
    } else {
      moneyness = 0.60 + 0.95 * u2; // mixed
    }

    const strike: f64 = spot * moneyness;
    // Mix ultra-short expiry (weekly) and multi-year LEAPS
    const expiry: f64 = regime == 3 ? (0.015 + 0.08 * u3) : (0.10 + 3.5 * u3);
    const rate: f64 = -0.01 + 0.075 * ((<f64>(i % 19)) / 18.0);
    const divYield: f64 = 0.04 * ((<f64>(i % 11)) / 10.0);
    const trueVol: f64 = 0.04 + 2.20 * (((<f64>((i * 7) % 37)) / 36.0) * 0.7 + 0.3 * u1);

    // Price with true volatility, then invert implied vol
    evaluateBSM(isCall, spot, strike, expiry, rate, divYield, trueVol);
    const mktPrice: f64 = bsPrice;

    solveImpliedVol(isCall, spot, strike, expiry, rate, divYield, mktPrice);

    totalIters += <u64>solvedIters;
    totalNewton += <u64>solvedNewtonSteps;
    totalBrent += <u64>solvedBrentSteps;

    if (solvedStatus == 0) {
      convergedCount++;
      const volErr: f64 = Math.abs(solvedVol - trueVol);
      if (volErr > maxVolErrBp && bsVega > 1e-4) {
        maxVolErrBp = volErr;
      }
      // Compute implied Greeks at solved volatility
      evaluateBSM(isCall, spot, strike, expiry, rate, divYield, solvedVol);
      sumDelta += bsDelta;
      sumGamma += bsGamma;
      sumVega += bsVega;
      sumVolga += bsVolga;
    }

    // Mix quantized solved vol (1e-8 precision) and residual into running FNV-1a digest
    if ((i & 7) == 0 || solvedStatus != 0) {
      hash = fnvMixU64(hash, quantizeF64(solvedVol, 1e8));
      hash = fnvMixU64(hash, quantizeF64(solvedResidual, 1e10));
      hash = fnvMixU64(hash, <u64>solvedStatus);
    }
  }

  hash = fnvMixU64(hash, convergedCount);
  hash = fnvMixU64(hash, totalIters);
  hash = fnvMixU64(hash, totalNewton);
  hash = fnvMixU64(hash, totalBrent);
  hash = fnvMixU64(hash, quantizeF64(sumDelta, 1e6));
  hash = fnvMixU64(hash, quantizeF64(sumGamma, 1e6));
  hash = fnvMixU64(hash, quantizeF64(sumVega, 1e6));
  hash = fnvMixU64(hash, quantizeF64(sumVolga, 1e5));
  hash = fnvMixU64(hash, quantizeF64(maxVolErrBp, 1e8));

  return hash;
}
