import { evalFresnel, gFresnel } from "./fresnel";

export const MAX_CURVE_PTS: i32 = 4096;

export const curveX = new StaticArray<f64>(MAX_CURVE_PTS);
export const curveY = new StaticArray<f64>(MAX_CURVE_PTS);

export class CurveMetrics {
  count: i32 = 0;
  arcLength: f64 = 0.0;
  minX: f64 = 0.0;
  minY: f64 = 0.0;
  maxX: f64 = 0.0;
  maxY: f64 = 0.0;
  turningSum: f64 = 0.0;
}

export const gMetrics = new CurveMetrics();

function gcd(aIn: i32, bIn: i32): i32 {
  let a = aIn < 0 ? -aIn : aIn;
  let b = bIn < 0 ? -bIn : bIn;
  while (b != 0) {
    const t = a % b;
    a = b;
    b = t;
  }
  return a == 0 ? 1 : a;
}

export function sampleEpitrochoid(
  R: i32,
  r: i32,
  d: f64,
  cx: f64,
  cy: f64,
  stepsPerRev: i32
): void {
  const g = gcd(R, r);
  const revolutions = r / g;
  const totalSteps = revolutions * stepsPerRev;
  const n = totalSteps < MAX_CURVE_PTS ? totalSteps : MAX_CURVE_PTS;
  const rSum = <f64>(R + r);
  const ratio = rSum / <f64>r;
  const tMax = 2.0 * Math.PI * <f64>revolutions;

  for (let i: i32 = 0; i < n; i++) {
    const t = (tMax * <f64>i) / <f64>n;
    const x = cx + rSum * Math.cos(t) - d * Math.cos(ratio * t);
    const y = cy + rSum * Math.sin(t) - d * Math.sin(ratio * t);
    unchecked((curveX[i] = x));
    unchecked((curveY[i] = y));
  }
  computeMetrics(n, true);
}

export function sampleHypotrochoid(
  R: i32,
  r: i32,
  d: f64,
  cx: f64,
  cy: f64,
  stepsPerRev: i32
): void {
  const g = gcd(R, r);
  const revolutions = r / g;
  const totalSteps = revolutions * stepsPerRev;
  const n = totalSteps < MAX_CURVE_PTS ? totalSteps : MAX_CURVE_PTS;
  const rDiff = <f64>(R - r);
  const ratio = rDiff / <f64>r;
  const tMax = 2.0 * Math.PI * <f64>revolutions;

  for (let i: i32 = 0; i < n; i++) {
    const t = (tMax * <f64>i) / <f64>n;
    const x = cx + rDiff * Math.cos(t) + d * Math.cos(ratio * t);
    const y = cy + rDiff * Math.sin(t) - d * Math.sin(ratio * t);
    unchecked((curveX[i] = x));
    unchecked((curveY[i] = y));
  }
  computeMetrics(n, true);
}

export function sampleLissajous(
  ax: f64,
  by: f64,
  wx: i32,
  wy: i32,
  delta: f64,
  cx: f64,
  cy: f64,
  samples: i32
): void {
  const n = samples < MAX_CURVE_PTS ? samples : MAX_CURVE_PTS;
  const twoPi = 2.0 * Math.PI;
  for (let i: i32 = 0; i < n; i++) {
    const t = (twoPi * <f64>i) / <f64>n;
    unchecked((curveX[i] = cx + ax * Math.sin(<f64>wx * t + delta)));
    unchecked((curveY[i] = cy + by * Math.sin(<f64>wy * t)));
  }
  computeMetrics(n, true);
}

export function sampleEulerSpiral(
  sMin: f64,
  sMax: f64,
  scale: f64,
  cx: f64,
  cy: f64,
  samples: i32
): void {
  const n = samples < MAX_CURVE_PTS ? samples : MAX_CURVE_PTS;
  const denom = <f64>(n > 1 ? n - 1 : 1);
  for (let i: i32 = 0; i < n; i++) {
    const s = sMin + ((sMax - sMin) * <f64>i) / denom;
    evalFresnel(s);
    unchecked((curveX[i] = cx + scale * gFresnel.c));
    unchecked((curveY[i] = cy + scale * gFresnel.s));
  }
  computeMetrics(n, false);
}

function computeMetrics(n: i32, closed: bool): void {
  gMetrics.count = n;
  if (n <= 0) return;

  let minX = unchecked(curveX[0]);
  let maxX = minX;
  let minY = unchecked(curveY[0]);
  let maxY = minY;
  let arc: f64 = 0.0;
  let turn: f64 = 0.0;

  for (let i: i32 = 0; i < n; i++) {
    const x = unchecked(curveX[i]);
    const y = unchecked(curveY[i]);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;

    if (i > 0) {
      const dx = x - unchecked(curveX[i - 1]);
      const dy = y - unchecked(curveY[i - 1]);
      arc += Math.sqrt(dx * dx + dy * dy);
    }
    if (i >= 2) {
      const dx0 = unchecked(curveX[i - 1]) - unchecked(curveX[i - 2]);
      const dy0 = unchecked(curveY[i - 1]) - unchecked(curveY[i - 2]);
      const dx1 = x - unchecked(curveX[i - 1]);
      const dy1 = y - unchecked(curveY[i - 1]);
      const cross = dx0 * dy1 - dy0 * dx1;
      const dot = dx0 * dx1 + dy0 * dy1;
      turn += Math.atan2(cross, dot);
    }
  }

  if (closed && n > 1) {
    const dx = unchecked(curveX[0]) - unchecked(curveX[n - 1]);
    const dy = unchecked(curveY[0]) - unchecked(curveY[n - 1]);
    arc += Math.sqrt(dx * dx + dy * dy);
  }

  gMetrics.minX = minX;
  gMetrics.maxX = maxX;
  gMetrics.minY = minY;
  gMetrics.maxY = maxY;
  gMetrics.arcLength = arc;
  gMetrics.turningSum = turn;
}
