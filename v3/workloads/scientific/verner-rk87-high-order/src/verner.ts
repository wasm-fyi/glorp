// 13-stage 8(7) embedded Runge-Kutta solver (Verner/Fehlberg high-order pair)
// Static memory.data buffers so zero GC/allocations and 100% idempotent.

export const MAX_DIM: i32 = 32;
const STAGES: i32 = 13;

export const Y_PTR: usize = memory.data(MAX_DIM * 8);
export const Y_NEXT_PTR: usize = memory.data(MAX_DIM * 8);
export const Y_TMP_PTR: usize = memory.data(MAX_DIM * 8);
export const ERR_PTR: usize = memory.data(MAX_DIM * 8);
export const K_PTR: usize = memory.data(STAGES * MAX_DIM * 8); // 13 * 32 * 8 = 3328 bytes
export const HASH_SCRATCH_PTR: usize = memory.data(64);

const C_PTR: usize = memory.data(13 * 8);
const A_PTR: usize = memory.data(13 * 13 * 8);
const B8_PTR: usize = memory.data(13 * 8);
const B7_PTR: usize = memory.data(13 * 8);

var gTableauReady: bool = false;

@inline
function setA(i: i32, j: i32, v: f64): void {
  store<f64>(A_PTR + <usize>((i * 13 + j) << 3), v);
}

@inline
function getA(i: i32, j: i32): f64 {
  return load<f64>(A_PTR + <usize>((i * 13 + j) << 3));
}

export function initVernerTableau(): void {
  if (gTableauReady) return;
  memory.fill(C_PTR, 0, 13 * 8);
  memory.fill(A_PTR, 0, 13 * 13 * 8);
  memory.fill(B8_PTR, 0, 13 * 8);
  memory.fill(B7_PTR, 0, 13 * 8);

  const cVals: StaticArray<f64> = [
    0.0,
    2.0 / 27.0,
    1.0 / 9.0,
    1.0 / 6.0,
    5.0 / 12.0,
    0.5,
    5.0 / 6.0,
    1.0 / 6.0,
    2.0 / 3.0,
    1.0 / 3.0,
    1.0,
    0.0,
    1.0,
  ];
  for (let i = 0; i < 13; i++) {
    store<f64>(C_PTR + <usize>(i << 3), unchecked(cVals[i]));
  }

  setA(1, 0, 2.0 / 27.0);
  setA(2, 0, 1.0 / 36.0); setA(2, 1, 1.0 / 12.0);
  setA(3, 0, 1.0 / 24.0); setA(3, 2, 1.0 / 8.0);
  setA(4, 0, 5.0 / 12.0); setA(4, 2, -25.0 / 16.0); setA(4, 3, 25.0 / 16.0);
  setA(5, 0, 1.0 / 20.0); setA(5, 3, 0.25); setA(5, 4, 0.2);
  setA(6, 0, -25.0 / 108.0); setA(6, 3, 125.0 / 108.0); setA(6, 4, -65.0 / 27.0); setA(6, 5, 125.0 / 54.0);
  setA(7, 0, 31.0 / 300.0); setA(7, 4, 61.0 / 225.0); setA(7, 5, -2.0 / 9.0); setA(7, 6, 13.0 / 900.0);
  setA(8, 0, 2.0); setA(8, 3, -53.0 / 6.0); setA(8, 4, 704.0 / 45.0); setA(8, 5, -107.0 / 9.0); setA(8, 6, 67.0 / 90.0); setA(8, 7, 3.0);
  setA(9, 0, -91.0 / 108.0); setA(9, 3, 23.0 / 108.0); setA(9, 4, -976.0 / 135.0); setA(9, 5, 311.0 / 54.0); setA(9, 6, -19.0 / 60.0); setA(9, 7, 17.0 / 6.0); setA(9, 8, -1.0 / 12.0);
  setA(10, 0, 2383.0 / 4100.0); setA(10, 3, -341.0 / 164.0); setA(10, 4, 4496.0 / 1025.0); setA(10, 5, -301.0 / 82.0); setA(10, 6, 2133.0 / 4100.0); setA(10, 7, 45.0 / 82.0); setA(10, 8, 45.0 / 164.0); setA(10, 9, 18.0 / 41.0);
  setA(11, 0, 3.0 / 205.0); setA(11, 5, -6.0 / 41.0); setA(11, 6, -3.0 / 205.0); setA(11, 7, -3.0 / 41.0); setA(11, 8, 3.0 / 41.0); setA(11, 9, 6.0 / 41.0);
  setA(12, 0, -1777.0 / 4100.0); setA(12, 3, -341.0 / 164.0); setA(12, 4, 4496.0 / 1025.0); setA(12, 5, -289.0 / 82.0); setA(12, 6, 2193.0 / 4100.0); setA(12, 7, 51.0 / 82.0); setA(12, 8, 33.0 / 164.0); setA(12, 9, 12.0 / 41.0); setA(12, 11, 1.0);

  const b8Vals: StaticArray<f64> = [
    0.0, 0.0, 0.0, 0.0, 0.0,
    34.0 / 105.0, 9.0 / 35.0, 9.0 / 35.0, 9.0 / 280.0, 9.0 / 280.0,
    0.0, 41.0 / 840.0, 41.0 / 840.0,
  ];
  const b7Vals: StaticArray<f64> = [
    41.0 / 840.0, 0.0, 0.0, 0.0, 0.0,
    34.0 / 105.0, 9.0 / 35.0, 9.0 / 35.0, 9.0 / 280.0, 9.0 / 280.0,
    41.0 / 840.0, 0.0, 0.0,
  ];
  for (let i = 0; i < 13; i++) {
    store<f64>(B8_PTR + <usize>(i << 3), unchecked(b8Vals[i]));
    store<f64>(B7_PTR + <usize>(i << 3), unchecked(b7Vals[i]));
  }
  gTableauReady = true;
}

export type RhsFn = (t: f64, yPtr: usize, kPtr: usize) => void;

export class IntegrationStats {
  accepted: u32 = 0;
  rejected: u32 = 0;
  minDt: f64 = 0.0;
  maxDt: f64 = 0.0;
}

export function integrateRk87(
  dim: i32,
  rhs: RhsFn,
  t0: f64,
  tEnd: f64,
  dtInit: f64,
  rtol: f64,
  atol: f64,
  maxSteps: u32
): IntegrationStats {
  initVernerTableau();
  const st = new IntegrationStats();
  st.minDt = dtInit;
  st.maxDt = dtInit;

  let t = t0;
  let dt = dtInit;
  const stride = dim << 3;
  const errCoeff: f64 = 41.0 / 840.0;

  for (let step: u32 = 0; step < maxSteps; step++) {
    if (t >= tEnd) break;
    if (t + dt > tEnd) dt = tEnd - t;

    // Stage 0
    rhs(t, Y_PTR, K_PTR);

    // Stages 1..12
    for (let s: i32 = 1; s < STAGES; s++) {
      const ts = t + load<f64>(C_PTR + <usize>(s << 3)) * dt;
      for (let d: i32 = 0; d < dim; d++) {
        let acc: f64 = 0.0;
        for (let j: i32 = 0; j < s; j++) {
          const aij = getA(s, j);
          if (aij != 0.0) {
            acc += aij * load<f64>(K_PTR + <usize>(j * stride + (d << 3)));
          }
        }
        store<f64>(Y_TMP_PTR + <usize>(d << 3), load<f64>(Y_PTR + <usize>(d << 3)) + dt * acc);
      }
      rhs(ts, Y_TMP_PTR, K_PTR + <usize>(s * stride));
    }

    // 8th-order solution and embedded 8-7 error norm
    let errSq: f64 = 0.0;
    for (let d: i32 = 0; d < dim; d++) {
      const off = <usize>(d << 3);
      const y0 = load<f64>(Y_PTR + off);
      const k5 = load<f64>(K_PTR + <usize>(5 * stride) + off);
      const k6 = load<f64>(K_PTR + <usize>(6 * stride) + off);
      const k7 = load<f64>(K_PTR + <usize>(7 * stride) + off);
      const k8 = load<f64>(K_PTR + <usize>(8 * stride) + off);
      const k9 = load<f64>(K_PTR + <usize>(9 * stride) + off);
      const k11 = load<f64>(K_PTR + <usize>(11 * stride) + off);
      const k12 = load<f64>(K_PTR + <usize>(12 * stride) + off);
      const k0 = load<f64>(K_PTR + off);
      const k10 = load<f64>(K_PTR + <usize>(10 * stride) + off);

      const incr =
        (34.0 / 105.0) * k5 +
        (9.0 / 35.0) * (k6 + k7) +
        (9.0 / 280.0) * (k8 + k9) +
        errCoeff * (k11 + k12);

      const yNew = y0 + dt * incr;
      store<f64>(Y_NEXT_PTR + off, yNew);

      const err = dt * errCoeff * ((k11 + k12) - (k0 + k10));
      const absY = Math.abs(y0);
      const absYn = Math.abs(yNew);
      const scale = atol + rtol * (absY > absYn ? absY : absYn);
      const r = err / scale;
      errSq += r * r;
    }

    const errNorm = Math.sqrt(errSq / <f64>dim);
    if (errNorm <= 1.0) {
      t += dt;
      memory.copy(Y_PTR, Y_NEXT_PTR, <usize>stride);
      st.accepted++;
      if (dt < st.minDt) st.minDt = dt;
      if (dt > st.maxDt) st.maxDt = dt;

      let fac: f64 = errNorm < 1e-15 ? 4.0 : 0.9 * Math.pow(errNorm, -0.125);
      if (fac > 3.5) fac = 3.5;
      if (fac < 0.5) fac = 0.5;
      dt *= fac;
    } else {
      st.rejected++;
      let fac: f64 = 0.9 * Math.pow(errNorm, -0.125);
      if (fac > 0.5) fac = 0.5;
      if (fac < 0.1) fac = 0.1;
      dt *= fac;
      if (dt < 1e-14) break;
    }
  }

  return st;
}
