export const GRID_NX: i32 = 41;
export const GRID_NY: i32 = 21;
export const GRID_NT: i32 = 9; // time slabs t in [0, 8.0], dt = 1.0
export const DOMAIN_X: f64 = 2.0;
export const DOMAIN_Y: f64 = 1.0;
export const DOMAIN_T: f64 = 8.0;

const PI: f64 = 3.14159265358979323846;

const TOTAL_CELLS: i32 = GRID_NT * GRID_NY * GRID_NX;
const U_TENSOR_PTR: usize = memory.data(TOTAL_CELLS * 8);
const V_TENSOR_PTR: usize = memory.data(TOTAL_CELLS * 8);

export const MODE_STEADY_GYRE: i32 = 0;
export const MODE_UNSTEADY_DOUBLE_GYRE: i32 = 1;

@inline
function tensorIdx(it: i32, iy: i32, ix: i32): i32 {
  return (it * GRID_NY + iy) * GRID_NX + ix;
}

@inline
function clampF64(x: f64, lo: f64, hi: f64): f64 {
  if (x < lo) return lo;
  if (x > hi) return hi;
  return x;
}

export function populateVelocityTensor(mode: i32): void {
  const dx = DOMAIN_X / <f64>(GRID_NX - 1);
  const dy = DOMAIN_Y / <f64>(GRID_NY - 1);
  const dt = DOMAIN_T / <f64>(GRID_NT - 1);
  const eps: f64 = mode == MODE_STEADY_GYRE ? 0.0 : 0.28;
  const A: f64 = 0.12;
  const omega: f64 = (2.0 * PI) / 8.0;

  for (let it: i32 = 0; it < GRID_NT; it++) {
    const t = <f64>it * dt;
    const s = eps * Math.sin(omega * t);
    const a = s;
    const b = 1.0 - 2.0 * s;
    for (let iy: i32 = 0; iy < GRID_NY; iy++) {
      const y = <f64>iy * dy;
      const piy = PI * y;
      const sin_piy = Math.sin(piy);
      const cos_piy = Math.cos(piy);
      for (let ix: i32 = 0; ix < GRID_NX; ix++) {
        const x = <f64>ix * dx;
        const f = a * x * x + b * x;
        const dfdx = 2.0 * a * x + b;
        const pif = PI * f;
        const off = <usize>tensorIdx(it, iy, ix) << 3;
        store<f64>(U_TENSOR_PTR + off, -PI * A * Math.sin(pif) * cos_piy);
        store<f64>(V_TENSOR_PTR + off, PI * A * Math.cos(pif) * sin_piy * dfdx);
      }
    }
  }
}

@inline
function loadU(idx: i32): f64 {
  return load<f64>(U_TENSOR_PTR + (<usize>idx << 3));
}

@inline
function loadV(idx: i32): f64 {
  return load<f64>(V_TENSOR_PTR + (<usize>idx << 3));
}

// Trilinear (bilinear in space + linear in time) velocity tensor lookup
export function sampleVelocity(x: f64, y: f64, t: f64, outPtr: usize, outSlot: i32): void {
  const xc = clampF64(x, 0.0, DOMAIN_X);
  const yc = clampF64(y, 0.0, DOMAIN_Y);
  const tc = clampF64(t, 0.0, DOMAIN_T);

  const fx = (xc / DOMAIN_X) * <f64>(GRID_NX - 1);
  const fy = (yc / DOMAIN_Y) * <f64>(GRID_NY - 1);
  const ft = (tc / DOMAIN_T) * <f64>(GRID_NT - 1);

  let ix = <i32>Math.floor(fx);
  let iy = <i32>Math.floor(fy);
  let it = <i32>Math.floor(ft);
  if (ix >= GRID_NX - 1) ix = GRID_NX - 2;
  if (iy >= GRID_NY - 1) iy = GRID_NY - 2;
  if (it >= GRID_NT - 1) it = GRID_NT - 2;

  const wx = fx - <f64>ix;
  const wy = fy - <f64>iy;
  const wt = ft - <f64>it;

  const i000 = tensorIdx(it, iy, ix);
  const i100 = i000 + 1;
  const i010 = i000 + GRID_NX;
  const i110 = i010 + 1;

  const strideT = GRID_NY * GRID_NX;
  const i001 = i000 + strideT;
  const i101 = i100 + strideT;
  const i011 = i010 + strideT;
  const i111 = i110 + strideT;

  const u0 = (1.0 - wy) * ((1.0 - wx) * loadU(i000) + wx * loadU(i100)) +
             wy * ((1.0 - wx) * loadU(i010) + wx * loadU(i110));
  const u1 = (1.0 - wy) * ((1.0 - wx) * loadU(i001) + wx * loadU(i101)) +
             wy * ((1.0 - wx) * loadU(i011) + wx * loadU(i111));

  const v0 = (1.0 - wy) * ((1.0 - wx) * loadV(i000) + wx * loadV(i100)) +
             wy * ((1.0 - wx) * loadV(i010) + wx * loadV(i110));
  const v1 = (1.0 - wy) * ((1.0 - wx) * loadV(i001) + wx * loadV(i101)) +
             wy * ((1.0 - wx) * loadV(i011) + wx * loadV(i111));

  const dst = outPtr + (<usize>outSlot << 3);
  store<f64>(dst, (1.0 - wt) * u0 + wt * u1);
  store<f64>(dst + 8, (1.0 - wt) * v0 + wt * v1);
}
