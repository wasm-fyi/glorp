import { normCdfInv, normPdf } from "./stats";

// Computes Cornish-Fisher expansion quantile:
// z_CF = z + (z^2 - 1)*S/6 + (z^3 - 3z)*K/24 - (2z^3 - 5z)*S^2/36
@inline
export function cornishFisherZ(z: f64, skew: f64, excessKurt: f64): f64 {
  const z2 = z * z;
  const z3 = z2 * z;
  return z
    + ((z2 - 1.0) * skew) / 6.0
    + ((z3 - 3.0 * z) * excessKurt) / 24.0
    - ((2.0 * z3 - 5.0 * z) * (skew * skew)) / 36.0;
}

// Evaluates Gaussian VaR, Cornish-Fisher Modified VaR, and Modified Expected Shortfall
// for loss at left-tail probability alpha (e.g. alpha = 0.01 for 99% VaR) over horizon H days.
// Stores [gaussVar, cfVar, modEs, zCf] at outPtr.
export function evaluatePortfolioRisk(
  mean1d: f64,
  std1d: f64,
  skew1d: f64,
  kurt1d: f64,
  alpha: f64,
  horizonDays: i32,
  notional: f64,
  outPtr: usize
): void {
  const h = <f64>horizonDays;
  const sqrtH = Math.sqrt(h);
  const muH = mean1d * h;
  const sigH = std1d * sqrtH;
  // Multi-horizon i.i.d. moment scaling
  const skewH = skew1d / sqrtH;
  const kurtH = kurt1d / h;

  const z = normCdfInv(alpha); // negative for left tail (e.g. -2.32635 at alpha=0.01)
  const zCf = cornishFisherZ(z, skewH, kurtH);

  // VaR expressed as positive loss magnitude
  const gaussVar = -(muH + z * sigH) * notional;
  const cfVar = -(muH + zCf * sigH) * notional;

  // Modified Expected Shortfall (Boudt, Peterson, Croux 2008 Edgeworth tail integral)
  const z2 = zCf * zCf;
  const z3 = z2 * zCf;
  const z4 = z3 * zCf;
  const g1 = (skewH / 6.0) * (1.0 - 2.0 * z2);
  const g2 = (kurtH / 24.0) * (z3 - 3.0 * zCf);
  const g3 = ((skewH * skewH) / 72.0) * (10.0 * zCf - 15.0 * z3 + 3.0 * z4);
  const tailFactor = (normPdf(zCf) / alpha) * (1.0 + g1 + g2 + g3);
  const modEs = (-muH + sigH * tailFactor) * notional;

  store<f64>(outPtr, gaussVar);
  store<f64>(outPtr + 8, cfVar);
  store<f64>(outPtr + 16, modEs);
  store<f64>(outPtr + 24, zCf);
}

// Computes Component VaR attribution across N assets scaled by the Cornish-Fisher multiplier.
export function computeComponentVar(
  covPtr: usize,
  weightsPtr: usize,
  compVarPtr: usize,
  N: i32,
  std1d: f64,
  zCf: f64,
  notional: f64
): f64 {
  let sumComp: f64 = 0.0;
  const scale = (-zCf * notional) / std1d;
  for (let i: i32 = 0; i < N; i++) {
    let covWi: f64 = 0.0;
    for (let j: i32 = 0; j < N; j++) {
      const cij = load<f64>(covPtr + (<usize>(i * N + j) << 3));
      const wj = load<f64>(weightsPtr + (<usize>j << 3));
      covWi += cij * wj;
    }
    const wi = load<f64>(weightsPtr + (<usize>i << 3));
    const cvar = wi * covWi * scale;
    store<f64>(compVarPtr + (<usize>i << 3), cvar);
    sumComp += cvar;
  }
  return sumComp;
}
