const HALF_PI: f64 = 1.5707963267948966;
const PI: f64 = 3.1415926535897932;

// 8-point Gauss-Legendre quadrature nodes and weights on [-1, 1]
const GL_NODES = StaticArray.fromArray<f64>([
  -0.9602898564975363, -0.7966664774136267, -0.525532409916329, -0.1834346424956498,
  0.1834346424956498, 0.525532409916329, 0.7966664774136267, 0.9602898564975363,
]);
const GL_WEIGHTS = StaticArray.fromArray<f64>([
  0.1012285362903763, 0.2223810344533745, 0.3137066458778873, 0.362683783378362,
  0.362683783378362, 0.3137066458778873, 0.2223810344533745, 0.1012285362903763,
]);

export class FresnelResult {
  c: f64 = 0.0;
  s: f64 = 0.0;
}

export const gFresnel = new FresnelResult();

/**
 * Evaluates normalized Fresnel cosine C(x) and sine S(x) integrals:
 *   C(x) = int_0^x cos(pi/2 * t^2) dt
 *   S(x) = int_0^x sin(pi/2 * t^2) dt
 * Uses Taylor series for |x| <= 1.8, composite Gauss-Legendre on [1.8, x] for 1.8 < |x| <= 5.0,
 * and asymptotic auxiliary functions f(x), g(x) for |x| > 5.0.
 */
export function evalFresnel(xIn: f64): void {
  const sign: f64 = xIn < 0.0 ? -1.0 : 1.0;
  const x: f64 = xIn < 0.0 ? -xIn : xIn;

  if (x <= 1.8) {
    const x2 = x * x;
    const x4 = x2 * x2;
    const hp = HALF_PI;
    const hp2 = hp * hp;

    // Cosine integral power series
    let termC = x;
    let sumC = termC;
    for (let n: i32 = 1; n <= 18; n++) {
      const d = <f64>(2 * n);
      termC *= -hp2 * x4 / ((d - 1.0) * d);
      sumC += termC / <f64>(4 * n + 1);
    }

    // Sine integral power series
    let termS = hp * x * x2;
    let sumS = termS / 3.0;
    for (let n: i32 = 1; n <= 18; n++) {
      const d = <f64>(2 * n + 1);
      termS *= -hp2 * x4 / ((d - 1.0) * d);
      sumS += termS / <f64>(4 * n + 3);
    }

    gFresnel.c = sign * sumC;
    gFresnel.s = sign * sumS;
    return;
  }

  if (x <= 5.0) {
    // Evaluate at anchor x0 = 1.8 via series, then integrate [1.8, x] with 4-panel GL-8
    evalFresnel(1.8);
    let cAcc = gFresnel.c;
    let sAcc = gFresnel.s;

    const panels: i32 = 4;
    const h = (x - 1.8) / <f64>panels;
    for (let p: i32 = 0; p < panels; p++) {
      const a = 1.8 + <f64>p * h;
      const b = a + h;
      const mid = 0.5 * (a + b);
      const half = 0.5 * h;
      let pc: f64 = 0.0;
      let ps: f64 = 0.0;
      for (let i: i32 = 0; i < 8; i++) {
        const t = mid + half * unchecked(GL_NODES[i]);
        const w = unchecked(GL_WEIGHTS[i]);
        const arg = HALF_PI * t * t;
        pc += w * Math.cos(arg);
        ps += w * Math.sin(arg);
      }
      cAcc += half * pc;
      sAcc += half * ps;
    }

    gFresnel.c = sign * cAcc;
    gFresnel.s = sign * sAcc;
    return;
  }

  // Asymptotic expansion for |x| > 5.0
  const pix2 = PI * x * x;
  const invPix2Sq = 1.0 / (pix2 * pix2);

  // f(x) ~ (1 / (pi * x)) * sum (-1)^k * (4k-1)!! / (pi*x^2)^(2k)
  let fTerm: f64 = 1.0;
  let fSum: f64 = 1.0;
  let gTerm: f64 = 1.0;
  let gSum: f64 = 1.0;

  for (let k: i32 = 1; k <= 5; k++) {
    const m = <f64>(4 * k);
    fTerm *= -(m - 3.0) * (m - 1.0) * invPix2Sq;
    fSum += fTerm;
    gTerm *= -(m - 1.0) * (m + 1.0) * invPix2Sq;
    gSum += gTerm;
  }

  const f = fSum / (PI * x);
  const g = gSum / (PI * pix2 * x);
  const arg = HALF_PI * x * x;
  const cosA = Math.cos(arg);
  const sinA = Math.sin(arg);

  gFresnel.c = sign * (0.5 + f * sinA - g * cosA);
  gFresnel.s = sign * (0.5 - f * cosA - g * sinA);
}
