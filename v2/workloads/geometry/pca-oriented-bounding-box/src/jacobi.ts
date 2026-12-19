import { COV_OUT } from "./simd_pca";

// Static 3x3 matrix A, original A_orig, eigenvector matrix V (row-major 3x3), eigenvalues
const MAT_A: usize = memory.data(72); // 9 x f64
const MAT_ORIG: usize = memory.data(72); // 9 x f64
export const MAT_V: usize = memory.data(72); // 9 x f64 (columns are eigenvectors)
export const EIG_VALS: usize = memory.data(24); // 3 x f64

@inline
function getA(r: i32, c: i32): f64 {
  return load<f64>(MAT_A + (((r * 3 + c) as usize) << 3));
}
@inline
function setA(r: i32, c: i32, val: f64): void {
  store<f64>(MAT_A + (((r * 3 + c) as usize) << 3), val);
}
@inline
export function getV(r: i32, c: i32): f64 {
  return load<f64>(MAT_V + (((r * 3 + c) as usize) << 3));
}
@inline
function setV(r: i32, c: i32, val: f64): void {
  store<f64>(MAT_V + (((r * 3 + c) as usize) << 3), val);
}

export function jacobiEigen3x3(): i32 {
  const cxx = load<f64>(COV_OUT + 0);
  const cyy = load<f64>(COV_OUT + 8);
  const czz = load<f64>(COV_OUT + 16);
  const cxy = load<f64>(COV_OUT + 24);
  const cxz = load<f64>(COV_OUT + 32);
  const cyz = load<f64>(COV_OUT + 40);

  setA(0, 0, cxx); setA(0, 1, cxy); setA(0, 2, cxz);
  setA(1, 0, cxy); setA(1, 1, cyy); setA(1, 2, cyz);
  setA(2, 0, cxz); setA(2, 1, cyz); setA(2, 2, czz);
  memory.copy(MAT_ORIG, MAT_A, 72);

  // Initialize V = I_3
  for (let i: i32 = 0; i < 9; i++) {
    store<f64>(MAT_V + ((i as usize) << 3), (i % 4 == 0) ? 1.0 : 0.0);
  }

  let sweeps: i32 = 0;
  for (let iter: i32 = 0; iter < 50; iter++) {
    sweeps++;
    // Pick largest off-diagonal element among (0,1), (0,2), (1,2)
    let p: i32 = 0;
    let q: i32 = 1;
    let maxOff: f64 = Math.abs(getA(0, 1));
    const a02 = Math.abs(getA(0, 2));
    if (a02 > maxOff) { maxOff = a02; p = 0; q = 2; }
    const a12 = Math.abs(getA(1, 2));
    if (a12 > maxOff) { maxOff = a12; p = 1; q = 2; }

    if (maxOff < 1e-12) break;

    const app = getA(p, p);
    const aqq = getA(q, q);
    const apq = getA(p, q);
    const tau = (aqq - app) / (2.0 * apq);
    const t: f64 = (tau >= 0.0)
      ? (1.0 / (tau + Math.sqrt(1.0 + tau * tau)))
      : (-1.0 / (-tau + Math.sqrt(1.0 + tau * tau)));
    const c: f64 = 1.0 / Math.sqrt(1.0 + t * t);
    const s: f64 = t * c;

    setA(p, p, app - t * apq);
    setA(q, q, aqq + t * apq);
    setA(p, q, 0.0);
    setA(q, p, 0.0);

    for (let r: i32 = 0; r < 3; r++) {
      if (r == p || r == q) continue;
      const arp = getA(r, p);
      const arq = getA(r, q);
      const nrp = c * arp - s * arq;
      const nrq = s * arp + c * arq;
      setA(r, p, nrp); setA(p, r, nrp);
      setA(r, q, nrq); setA(q, r, nrq);
    }

    for (let r: i32 = 0; r < 3; r++) {
      const vrp = getV(r, p);
      const vrq = getV(r, q);
      setV(r, p, c * vrp - s * vrq);
      setV(r, q, s * vrp + c * vrq);
    }
  }

  store<f64>(EIG_VALS + 0, getA(0, 0));
  store<f64>(EIG_VALS + 8, getA(1, 1));
  store<f64>(EIG_VALS + 16, getA(2, 2));

  // Sort eigenvalues descending and permute columns of V
  for (let i: i32 = 0; i < 2; i++) {
    for (let j: i32 = i + 1; j < 3; j++) {
      const li = load<f64>(EIG_VALS + ((i as usize) << 3));
      const lj = load<f64>(EIG_VALS + ((j as usize) << 3));
      if (lj > li) {
        store<f64>(EIG_VALS + ((i as usize) << 3), lj);
        store<f64>(EIG_VALS + ((j as usize) << 3), li);
        for (let r: i32 = 0; r < 3; r++) {
          const tmp = getV(r, i);
          setV(r, i, getV(r, j));
          setV(r, j, tmp);
        }
      }
    }
  }

  // Enforce right-handed basis: col2 = col0 x col1
  const e0x = getV(0, 0); const e0y = getV(1, 0); const e0z = getV(2, 0);
  const e1x = getV(0, 1); const e1y = getV(1, 1); const e1z = getV(2, 1);
  let c2x = e0y * e1z - e0z * e1y;
  let c2y = e0z * e1x - e0x * e1z;
  let c2z = e0x * e1y - e0y * e1x;
  const len = Math.sqrt(c2x * c2x + c2y * c2y + c2z * c2z);
  if (len > 1e-12) {
    c2x /= len; c2y /= len; c2z /= len;
  }
  setV(0, 2, c2x); setV(1, 2, c2y); setV(2, 2, c2z);

  return sweeps;
}

export function verifyEigenDecomposition(): bool {
  // Check orthonormality V^T V == I and residual ||A_orig v_k - lambda_k v_k||
  for (let i: i32 = 0; i < 3; i++) {
    for (let j: i32 = 0; j < 3; j++) {
      let d: f64 = 0.0;
      for (let r: i32 = 0; r < 3; r++) d += getV(r, i) * getV(r, j);
      const target: f64 = (i == j) ? 1.0 : 0.0;
      if (Math.abs(d - target) > 1e-5) return false;
    }
  }

  for (let k: i32 = 0; k < 3; k++) {
    const lam = load<f64>(EIG_VALS + ((k as usize) << 3));
    const vx = getV(0, k); const vy = getV(1, k); const vz = getV(2, k);
    for (let r: i32 = 0; r < 3; r++) {
      const a0 = load<f64>(MAT_ORIG + (((r * 3 + 0) as usize) << 3));
      const a1 = load<f64>(MAT_ORIG + (((r * 3 + 1) as usize) << 3));
      const a2 = load<f64>(MAT_ORIG + (((r * 3 + 2) as usize) << 3));
      const av = a0 * vx + a1 * vy + a2 * vz;
      const lv = lam * getV(r, k);
      if (Math.abs(av - lv) > 1e-3) return false;
    }
  }
  return true;
}
