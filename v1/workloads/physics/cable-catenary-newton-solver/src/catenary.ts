// Analytic inextensible catenary solver using hyperbolic sinh/cosh Newton-Raphson

export let solParamA: f64 = 0.0;
export let solHorizTension: f64 = 0.0;
export let solMaxTension: f64 = 0.0;
export let solLeftVert: f64 = 0.0;
export let solRightVert: f64 = 0.0;
export let solMidSag: f64 = 0.0;
export let solLowX: f64 = 0.0;
export let solLowY: f64 = 0.0;
export let solIters: i32 = 0;

@inline
function sinhSafe(x: f64): f64 {
  const ex = Math.exp(x);
  return 0.5 * (ex - 1.0 / ex);
}

@inline
function coshSafe(x: f64): f64 {
  const ex = Math.exp(x);
  return 0.5 * (ex + 1.0 / ex);
}

// Solves 2*a*sinh(h/(2a)) = sqrt(L^2 - v^2) via safeguarded Newton-Raphson on u = h/(2a)
export function solveCatenarySpan(hSpan: f64, vRise: f64, cableLen: f64, weightPerM: f64): bool {
  const chordSq = hSpan * hSpan + vRise * vRise;
  if (hSpan <= 1e-9 || cableLen * cableLen <= chordSq + 1e-12) {
    return false;
  }

  const d = Math.sqrt(cableLen * cableLen - vRise * vRise);
  const target = d / hSpan; // > 1.0

  // Initial bracket [uLo, uHi] and asymptotic initial guess
  let uLo: f64 = 1e-8;
  let uHi: f64 = 1.0;
  while (sinhSafe(uHi) / uHi < target && uHi < 24.0) {
    uHi *= 2.0;
  }
  let u: f64 = target < 1.35
    ? Math.sqrt(6.0 * (target - 1.0))
    : Math.log(2.0 * target * Math.log(2.0 * target + 1.0));
  if (u <= uLo || u >= uHi) u = 0.5 * (uLo + uHi);

  let iters: i32 = 0;
  for (let it: i32 = 0; it < 40; it++) {
    iters = it + 1;
    const s = sinhSafe(u);
    const c = coshSafe(u);
    const g = s / u - target;
    if (Math.abs(g) < 1e-13) break;

    if (g < 0.0) uLo = u;
    else uHi = u;

    const dg = (u * c - s) / (u * u);
    const cand = u - g / dg;
    u = (cand > uLo && cand < uHi) ? cand : 0.5 * (uLo + uHi);
  }

  const a = hSpan / (2.0 * u);
  // Shift x0 so y(0)=0 and y(hSpan)=vRise: y(x) = a * (cosh((x - x0)/a) - cosh(x0/a))
  const x0 = 0.5 * hSpan - 0.5 * a * Math.log((cableLen + vRise) / (cableLen - vRise));
  const c0 = coshSafe(x0 / a);

  // Verify endpoint height residual and arc length residual
  const uR = (hSpan - x0) / a;
  const uL = -x0 / a;
  const yEnd = a * (coshSafe(uR) - c0);
  const sEnd = a * (sinhSafe(uR) - sinhSafe(uL));
  if (Math.abs(yEnd - vRise) > 1e-6 * (1.0 + cableLen)) return false;
  if (Math.abs(sEnd - cableLen) > 1e-6 * (1.0 + cableLen)) return false;

  const H = weightPerM * a;
  const Va = -H * sinhSafe(uL); // upward reaction at left anchor
  const Vb = H * sinhSafe(uR);  // upward reaction at right anchor
  // Static vertical equilibrium check: Va + Vb = weightPerM * cableLen
  if (Math.abs((Va + Vb) - weightPerM * cableLen) > 1e-5 * weightPerM * cableLen) return false;

  const Ta = Math.sqrt(H * H + Va * Va);
  const Tb = Math.sqrt(H * H + Vb * Vb);

  const midX = 0.5 * hSpan;
  const yMid = a * (coshSafe((midX - x0) / a) - c0);
  const chordMid = 0.5 * vRise;

  solParamA = a;
  solHorizTension = H;
  solMaxTension = Ta > Tb ? Ta : Tb;
  solLeftVert = Va;
  solRightVert = Vb;
  solMidSag = chordMid - yMid;
  solLowX = x0;
  solLowY = a * (1.0 - c0);
  solIters = iters;
  return true;
}

export function evalCatenaryY(x: f64): f64 {
  const a = solParamA;
  return a * (coshSafe((x - solLowX) / a) - coshSafe(solLowX / a));
}
