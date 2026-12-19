export const NUM_PTS: i32 = 160;
const TWO_PI: f64 = 6.283185307179586;

const PATH_X_PTR: usize = memory.data(NUM_PTS * 8);
const PATH_Y_PTR: usize = memory.data(NUM_PTS * 8);
const PATH_THETA_PTR: usize = memory.data(NUM_PTS * 8);
const PATH_KAPPA_PTR: usize = memory.data(NUM_PTS * 8);

// Scratch output slots for segment projection: [nearestIdx, cte, thetaP, kappa]
export const PROJ_OUT_PTR: usize = memory.data(4 * 8);

@inline
export function wrapAngle(a: f64): f64 {
  let x = a;
  while (x > Math.PI) x -= TWO_PI;
  while (x < -Math.PI) x += TWO_PI;
  return x;
}

@inline
export function getPathX(i: i32): f64 {
  return load<f64>(PATH_X_PTR + <usize>(i << 3));
}

@inline
export function getPathY(i: i32): f64 {
  return load<f64>(PATH_Y_PTR + <usize>(i << 3));
}

@inline
export function getPathTheta(i: i32): f64 {
  return load<f64>(PATH_THETA_PTR + <usize>(i << 3));
}

@inline
export function getPathKappa(i: i32): f64 {
  return load<f64>(PATH_KAPPA_PTR + <usize>(i << 3));
}

export function buildTestTrack(): void {
  // Large smooth oval + chicane circuit (~140 m x 80 m) suited for high-speed tracking
  for (let i: i32 = 0; i < NUM_PTS; i++) {
    const t = (TWO_PI * <f64>i) / <f64>NUM_PTS;
    const x = 68.0 * Math.cos(t) + 8.5 * Math.cos(3.0 * t);
    const y = 38.0 * Math.sin(t) + 9.0 * Math.sin(2.0 * t);
    store<f64>(PATH_X_PTR + <usize>(i << 3), x);
    store<f64>(PATH_Y_PTR + <usize>(i << 3), y);
  }

  for (let i: i32 = 0; i < NUM_PTS; i++) {
    const prev = (i + NUM_PTS - 1) % NUM_PTS;
    const next = (i + 1) % NUM_PTS;
    const x0 = getPathX(prev);
    const y0 = getPathY(prev);
    const x1 = getPathX(i);
    const y1 = getPathY(i);
    const x2 = getPathX(next);
    const y2 = getPathY(next);

    const dx = x2 - x0;
    const dy = y2 - y0;
    store<f64>(PATH_THETA_PTR + <usize>(i << 3), Math.atan2(dy, dx));

    // Signed Menger curvature
    const abx = x1 - x0;
    const aby = y1 - y0;
    const bcx = x2 - x1;
    const bcy = y2 - y1;
    const cax = x0 - x2;
    const cay = y0 - y2;
    const area2 = abx * bcy - aby * bcx;
    const la = Math.sqrt(abx * abx + aby * aby);
    const lb = Math.sqrt(bcx * bcx + bcy * bcy);
    const lc = Math.sqrt(cax * cax + cay * cay);
    const denom = la * lb * lc;
    const kappa = denom > 1e-9 ? (2.0 * area2) / denom : 0.0;
    store<f64>(PATH_KAPPA_PTR + <usize>(i << 3), kappa);
  }
}

export function projectFrontAxle(xf: f64, yf: f64, hintIdx: i32): i32 {
  let bestIdx: i32 = hintIdx;
  let bestDist2: f64 = 1e30;
  let bestCte: f64 = 0.0;
  let bestTheta: f64 = 0.0;
  let bestKappa: f64 = 0.0;

  // Search local window first
  for (let off: i32 = 0; off < 32; off++) {
    const i0 = (hintIdx + NUM_PTS - 6 + off) % NUM_PTS;
    const i1 = (i0 + 1) % NUM_PTS;
    const ax = getPathX(i0);
    const ay = getPathY(i0);
    const bx = getPathX(i1);
    const by = getPathY(i1);
    const sx = bx - ax;
    const sy = by - ay;
    const len2 = sx * sx + sy * sy;
    if (len2 < 1e-12) continue;

    let u = ((xf - ax) * sx + (yf - ay) * sy) / len2;
    if (u < 0.0) u = 0.0;
    else if (u > 1.0) u = 1.0;

    const px = ax + u * sx;
    const py = ay + u * sy;
    const dx = xf - px;
    const dy = yf - py;
    const d2 = dx * dx + dy * dy;
    if (d2 < bestDist2) {
      bestDist2 = d2;
      bestIdx = i0;
      const len = Math.sqrt(len2);
      const tx = sx / len;
      const ty = sy / len;
      // Right-hand signed cross-track error: positive when front axle is to the right of tangent
      bestCte = dx * ty - dy * tx;
      bestTheta = Math.atan2(ty, tx);
      bestKappa = getPathKappa(i0) * (1.0 - u) + getPathKappa(i1) * u;
    }
  }

  // Global fallback if far from window
  if (bestDist2 > 64.0) {
    for (let i0: i32 = 0; i0 < NUM_PTS; i0++) {
      const i1 = (i0 + 1) % NUM_PTS;
      const ax = getPathX(i0);
      const ay = getPathY(i0);
      const bx = getPathX(i1);
      const by = getPathY(i1);
      const sx = bx - ax;
      const sy = by - ay;
      const len2 = sx * sx + sy * sy;
      if (len2 < 1e-12) continue;
      let u = ((xf - ax) * sx + (yf - ay) * sy) / len2;
      if (u < 0.0) u = 0.0;
      else if (u > 1.0) u = 1.0;
      const px = ax + u * sx;
      const py = ay + u * sy;
      const dx = xf - px;
      const dy = yf - py;
      const d2 = dx * dx + dy * dy;
      if (d2 < bestDist2) {
        bestDist2 = d2;
        bestIdx = i0;
        const len = Math.sqrt(len2);
        const tx = sx / len;
        const ty = sy / len;
        bestCte = dx * ty - dy * tx;
        bestTheta = Math.atan2(ty, tx);
        bestKappa = getPathKappa(i0) * (1.0 - u) + getPathKappa(i1) * u;
      }
    }
  }

  store<f64>(PROJ_OUT_PTR + 0, <f64>bestIdx);
  store<f64>(PROJ_OUT_PTR + 8, bestCte);
  store<f64>(PROJ_OUT_PTR + 16, bestTheta);
  store<f64>(PROJ_OUT_PTR + 24, bestKappa);
  return bestIdx;
}
