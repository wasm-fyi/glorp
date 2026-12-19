import { evaluateBSM, bsPrice, bsVega } from "./bms";

export let solvedVol: f64 = 0.0;
export let solvedResidual: f64 = 0.0;
export let solvedIters: u32 = 0;
export let solvedNewtonSteps: u32 = 0;
export let solvedBrentSteps: u32 = 0;
export let solvedStatus: u32 = 0; // 0 = ok, 1 = below intrinsic, 2 = above upper bound

const SIGMA_MIN: f64 = 1e-5;
const SIGMA_MAX: f64 = 8.0;
const ABS_PRICE_TOL: f64 = 1e-11;
const VOL_TOL: f64 = 1e-12;
const MAX_ITERS: u32 = 64;
const VEGA_FLOOR: f64 = 1e-12;

@inline
function evalObj(
  isCall: bool,
  spot: f64,
  strike: f64,
  expiry: f64,
  rate: f64,
  divYield: f64,
  sigma: f64,
  targetPrice: f64
): f64 {
  evaluateBSM(isCall, spot, strike, expiry, rate, divYield, sigma);
  return bsPrice - targetPrice;
}

/**
 * Hybrid Newton-Raphson + Brent safeguarded implied-volatility solver.
 * Maintains a verified root bracket [lo, hi], taking quadratic Newton steps whenever
 * Vega is well-conditioned and the Newton iterate remains strictly inside the bracket
 * with sufficient contraction; falls back seamlessly to Brent (IQI/secant/bisection).
 */
export function solveImpliedVol(
  isCall: bool,
  spot: f64,
  strike: f64,
  expiry: f64,
  rate: f64,
  divYield: f64,
  targetPrice: f64
): void {
  solvedNewtonSteps = 0;
  solvedBrentSteps = 0;
  solvedIters = 0;

  const dfR: f64 = Math.exp(-rate * expiry);
  const dfQ: f64 = Math.exp(-divYield * expiry);
  const discSpot: f64 = spot * dfQ;
  const discStrike: f64 = strike * dfR;

  const intrinsic: f64 = isCall
    ? (discSpot > discStrike ? discSpot - discStrike : 0.0)
    : (discStrike > discSpot ? discStrike - discSpot : 0.0);
  const upperBound: f64 = isCall ? discSpot : discStrike;

  if (targetPrice <= intrinsic + 1e-14) {
    solvedVol = SIGMA_MIN;
    solvedResidual = Math.abs(targetPrice - intrinsic);
    solvedStatus = 1;
    return;
  }
  if (targetPrice >= upperBound - 1e-14) {
    solvedVol = SIGMA_MAX;
    solvedResidual = Math.abs(upperBound - targetPrice);
    solvedStatus = 2;
    return;
  }

  let lo: f64 = SIGMA_MIN;
  let hi: f64 = SIGMA_MAX;
  let fLo: f64 = evalObj(isCall, spot, strike, expiry, rate, divYield, lo, targetPrice);
  let fHi: f64 = evalObj(isCall, spot, strike, expiry, rate, divYield, hi, targetPrice);

  if (fLo >= 0.0) {
    solvedVol = lo;
    solvedResidual = Math.abs(fLo);
    solvedStatus = 0;
    return;
  }
  while (fHi < 0.0 && hi < 32.0) {
    lo = hi;
    fLo = fHi;
    hi *= 2.0;
    fHi = evalObj(isCall, spot, strike, expiry, rate, divYield, hi, targetPrice);
  }
  if (fHi <= 0.0) {
    solvedVol = hi;
    solvedResidual = Math.abs(fHi);
    solvedStatus = 2;
    return;
  }

  // Corrado-Miller / Brenner-Subrahmanyam starting guess clamped inside (lo, hi)
  const forwardDiff: f64 = discSpot - discStrike;
  const timeValue: f64 = targetPrice - 0.5 * (isCall ? forwardDiff : -forwardDiff);
  const sqrtTerm: f64 = timeValue * timeValue - (forwardDiff * forwardDiff) / 3.14159265358979323846;
  let x: f64;
  if (sqrtTerm > 0.0) {
    x = (Math.sqrt(6.28318530717958647692 / expiry) / (discSpot + discStrike)) * (timeValue + Math.sqrt(sqrtTerm));
  } else {
    x = Math.sqrt(6.28318530717958647692 / expiry) * (targetPrice / (spot > 1e-12 ? spot : 1.0));
  }
  if (!(x > lo && x < hi)) {
    x = 0.5 * (lo + hi);
  }

  // Brent state: [a, b] where b is current best bracket endpoint and c is previous iterate
  let a: f64 = lo;
  let fa: f64 = fLo;
  let b: f64 = hi;
  let fb: f64 = fHi;
  if (Math.abs(fa) < Math.abs(fb)) {
    const tmpA: f64 = a; a = b; b = tmpA;
    const tmpFa: f64 = fa; fa = fb; fb = tmpFa;
  }
  let c: f64 = a;
  let fc: f64 = fa;
  let d: f64 = b - a;
  let e: f64 = d;

  let fx: f64 = evalObj(isCall, spot, strike, expiry, rate, divYield, x, targetPrice);
  let vega: f64 = bsVega;
  let prevStep: f64 = hi - lo;

  for (let iter: u32 = 1; iter <= MAX_ITERS; iter++) {
    solvedIters = iter;

    if (Math.abs(fx) <= ABS_PRICE_TOL || (hi - lo) <= VOL_TOL * (1.0 + x)) {
      solvedVol = x;
      solvedResidual = Math.abs(fx);
      solvedStatus = 0;
      return;
    }

    // Tighten outer bracket [lo, hi]
    if (fx < 0.0) {
      lo = x;
      fLo = fx;
    } else {
      hi = x;
      fHi = fx;
    }

    // Maintain Brent bracket invariant: fb and fc have opposite signs, |fb| <= |fc|
    if ((fx < 0.0 && fHi > 0.0) || (fx > 0.0 && fLo < 0.0)) {
      a = fx < 0.0 ? lo : hi;
      fa = fx < 0.0 ? fLo : fHi;
      b = fx < 0.0 ? hi : lo;
      fb = fx < 0.0 ? fHi : fLo;
      if (Math.abs(fa) < Math.abs(fb)) {
        const tmpA: f64 = a; a = b; b = tmpA;
        const tmpFa: f64 = fa; fa = fb; fb = tmpFa;
      }
      c = a;
      fc = fa;
      d = b - a;
      e = d;
    }

    // Check safeguarded Newton-Raphson step
    let useNewton: bool = false;
    let nextX: f64 = x;

    if (vega > VEGA_FLOOR) {
      const newtonDelta: f64 = fx / vega;
      const cand: f64 = x - newtonDelta;
      const absDelta: f64 = Math.abs(newtonDelta);
      // Accept Newton if strictly inside open bracket and making superlinear/contracting progress
      if (cand > lo + 1e-15 && cand < hi - 1e-15 && absDelta < 0.75 * prevStep) {
        useNewton = true;
        nextX = cand;
        prevStep = absDelta;
      }
    }

    if (!useNewton) {
      // Brent safeguarded step on [lo, hi]
      // Choose endpoints a=lo, b=hi ordered by smaller |f|
      let ba: f64 = lo;
      let fba: f64 = fLo;
      let bb: f64 = hi;
      let fbb: f64 = fHi;
      if (Math.abs(fba) < Math.abs(fbb)) {
        ba = hi; fba = fHi;
        bb = lo; fbb = fLo;
      }

      const m: f64 = 0.5 * (ba - bb);
      let s: f64 = 0.0;
      if (Math.abs(e) > VOL_TOL && Math.abs(fc) > Math.abs(fbb)) {
        // Inverse quadratic interpolation when a, b, c distinct
        if (ba != c && fc != fba && fc != fbb && fba != fbb) {
          const r1: f64 = fbb / fc;
          const r2: f64 = fbb / fba;
          const r3: f64 = fba / fc;
          const p: f64 = r2 * (2.0 * m * r3 * (r3 - r1) - (bb - ba) * (r1 - 1.0));
          const q: f64 = (r3 - 1.0) * (r1 - 1.0) * (r2 - 1.0);
          s = q != 0.0 ? -p / q : m;
        } else {
          // Secant step
          s = fbb * (bb - ba) / (fba - fbb);
        }
        const cond1: bool = Math.abs(2.0 * s) < Math.min(3.0 * Math.abs(m) - VOL_TOL, Math.abs(e));
        if (cond1 && bb + s > lo && bb + s < hi) {
          e = d;
          d = s;
        } else {
          d = m;
          e = m;
        }
      } else {
        d = m;
        e = m;
      }
      c = bb;
      fc = fbb;
      nextX = bb + d;
      if (!(nextX > lo && nextX < hi)) {
        nextX = 0.5 * (lo + hi);
      }
      prevStep = Math.abs(nextX - x);
      solvedBrentSteps++;
    } else {
      solvedNewtonSteps++;
    }

    x = nextX;
    fx = evalObj(isCall, spot, strike, expiry, rate, divYield, x, targetPrice);
    vega = bsVega;
  }

  solvedVol = x;
  solvedResidual = Math.abs(fx);
  solvedStatus = 0;
}
