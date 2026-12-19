import { DOMAIN_X, DOMAIN_Y } from "./field";
import { integrateRK45 } from "./rk45";

export const FTLE_NX: i32 = 24;
export const FTLE_NY: i32 = 12;

export const FTLE_FIELD_PTR: usize = memory.data(FTLE_NX * FTLE_NY * 8);
export const RIBBON_X_PTR: usize = memory.data(32 * 8);
export const RIBBON_Y_PTR: usize = memory.data(32 * 8);
export const RIBBON_ARC_PTR: usize = memory.data(32 * 8);

const RK_OUT_PTR: usize = memory.data(4 * 8);

@inline
function loadF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + (<usize>idx << 3));
}

@inline
function storeF64(ptr: usize, idx: i32, val: f64): void {
  store<f64>(ptr + (<usize>idx << 3), val);
}

export function traceTracerRibbon(numSeeds: i32, tStart: f64, tEnd: f64, isStreamline: bool): f64 {
  let totalArc: f64 = 0.0;
  for (let i: i32 = 0; i < numSeeds; i++) {
    const s = (<f64>i + 0.5) / <f64>numSeeds;
    const x0 = 0.25 + 1.50 * s;
    const y0 = 0.15 + 0.70 * s;
    integrateRK45(x0, y0, tStart, tEnd, isStreamline, 1e-6, RK_OUT_PTR);
    const ex = loadF64(RK_OUT_PTR, 0);
    const ey = loadF64(RK_OUT_PTR, 1);
    const arc = loadF64(RK_OUT_PTR, 2);
    storeF64(RIBBON_X_PTR, i, ex);
    storeF64(RIBBON_Y_PTR, i, ey);
    storeF64(RIBBON_ARC_PTR, i, arc);
    totalArc += arc;
  }
  return totalArc;
}

export function computeFTLEField(tStart: f64, tEnd: f64): f64 {
  const delta: f64 = 0.006;
  const inv2Delta: f64 = 1.0 / (2.0 * delta);
  const absT = Math.abs(tEnd - tStart);
  const marginX: f64 = 0.08;
  const marginY: f64 = 0.08;
  const dxGrid = (DOMAIN_X - 2.0 * marginX) / <f64>(FTLE_NX - 1);
  const dyGrid = (DOMAIN_Y - 2.0 * marginY) / <f64>(FTLE_NY - 1);

  let maxFtle: f64 = 0.0;

  for (let iy: i32 = 0; iy < FTLE_NY; iy++) {
    const y = marginY + <f64>iy * dyGrid;
    for (let ix: i32 = 0; ix < FTLE_NX; ix++) {
      const x = marginX + <f64>ix * dxGrid;

      integrateRK45(x + delta, y, tStart, tEnd, false, 1e-5, RK_OUT_PTR);
      const xp_x = loadF64(RK_OUT_PTR, 0);
      const xp_y = loadF64(RK_OUT_PTR, 1);

      integrateRK45(x - delta, y, tStart, tEnd, false, 1e-5, RK_OUT_PTR);
      const xm_x = loadF64(RK_OUT_PTR, 0);
      const xm_y = loadF64(RK_OUT_PTR, 1);

      integrateRK45(x, y + delta, tStart, tEnd, false, 1e-5, RK_OUT_PTR);
      const yp_x = loadF64(RK_OUT_PTR, 0);
      const yp_y = loadF64(RK_OUT_PTR, 1);

      integrateRK45(x, y - delta, tStart, tEnd, false, 1e-5, RK_OUT_PTR);
      const ym_x = loadF64(RK_OUT_PTR, 0);
      const ym_y = loadF64(RK_OUT_PTR, 1);

      const f00 = (xp_x - xm_x) * inv2Delta;
      const f10 = (xp_y - xm_y) * inv2Delta;
      const f01 = (yp_x - ym_x) * inv2Delta;
      const f11 = (yp_y - ym_y) * inv2Delta;

      const c00 = f00 * f00 + f10 * f10;
      const c01 = f00 * f01 + f10 * f11;
      const c11 = f01 * f01 + f11 * f11;

      const trace = c00 + c11;
      const diff = c00 - c11;
      const disc = Math.sqrt(diff * diff + 4.0 * c01 * c01);
      let lambdaMax = 0.5 * (trace + disc);
      if (lambdaMax < 1.0) lambdaMax = 1.0;

      const ftle = (0.5 / absT) * Math.log(lambdaMax);
      storeF64(FTLE_FIELD_PTR, iy * FTLE_NX + ix, ftle);
      if (ftle > maxFtle) maxFtle = ftle;
    }
  }
  return maxFtle;
}
