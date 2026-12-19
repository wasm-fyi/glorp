import { getF64, setF64 } from "./mem";

// 7-point Dunavant degree-5 quadrature on reference triangle {(xi, eta): xi >= 0, eta >= 0, xi + eta <= 1}
// Weights sum to 0.5 (area of reference triangle).
export const TRI_QP: i32 = 7;

export const triXi: usize = memory.data(7 * 8);
export const triEta: usize = memory.data(7 * 8);
export const triW: usize = memory.data(7 * 8);

// 3-point Gauss-Legendre quadrature on [0, 1] (weights sum to 1.0)
export const EDGE_QP: i32 = 3;
export const edgeT: usize = memory.data(3 * 8);
export const edgeW: usize = memory.data(3 * 8);

// Scratch buffers for P2 shape functions & gradients
export const phi2D: usize = memory.data(6 * 8);
export const dPhiDxi: usize = memory.data(6 * 8);
export const dPhiDeta: usize = memory.data(6 * 8);

export const psi1D: usize = memory.data(3 * 8);
export const dPsiDt: usize = memory.data(3 * 8);

export function initQuadrature(): void {
  const a1: f64 = 0.059715871789770;
  const b1: f64 = 0.470142064105115;
  const w1: f64 = 0.132394152788506 * 0.5;

  const a2: f64 = 0.797426985353087;
  const b2: f64 = 0.101286507323456;
  const w2: f64 = 0.125939180544827 * 0.5;

  setF64(triXi, 0, 1.0 / 3.0);
  setF64(triEta, 0, 1.0 / 3.0);
  setF64(triW, 0, 0.225 * 0.5);

  setF64(triXi, 1, a1); setF64(triEta, 1, b1); setF64(triW, 1, w1);
  setF64(triXi, 2, b1); setF64(triEta, 2, a1); setF64(triW, 2, w1);
  setF64(triXi, 3, b1); setF64(triEta, 3, b1); setF64(triW, 3, w1);

  setF64(triXi, 4, a2); setF64(triEta, 4, b2); setF64(triW, 4, w2);
  setF64(triXi, 5, b2); setF64(triEta, 5, a2); setF64(triW, 5, w2);
  setF64(triXi, 6, b2); setF64(triEta, 6, b2); setF64(triW, 6, w2);

  const s35: f64 = Math.sqrt(3.0 / 5.0);
  setF64(edgeT, 0, 0.5 * (1.0 - s35));
  setF64(edgeT, 1, 0.5);
  setF64(edgeT, 2, 0.5 * (1.0 + s35));

  setF64(edgeW, 0, 5.0 / 18.0);
  setF64(edgeW, 1, 8.0 / 18.0);
  setF64(edgeW, 2, 5.0 / 18.0);
}

export function evalP2Triangle(xi: f64, eta: f64): void {
  const l0: f64 = 1.0 - xi - eta;
  const l1: f64 = xi;
  const l2: f64 = eta;

  setF64(phi2D, 0, l0 * (2.0 * l0 - 1.0));
  setF64(phi2D, 1, l1 * (2.0 * l1 - 1.0));
  setF64(phi2D, 2, l2 * (2.0 * l2 - 1.0));
  setF64(phi2D, 3, 4.0 * l0 * l1);
  setF64(phi2D, 4, 4.0 * l1 * l2);
  setF64(phi2D, 5, 4.0 * l2 * l0);

  const dl0: f64 = 4.0 * l0 - 1.0;
  const dl1: f64 = 4.0 * l1 - 1.0;
  const dl2: f64 = 4.0 * l2 - 1.0;

  setF64(dPhiDxi, 0, -dl0);
  setF64(dPhiDxi, 1, dl1);
  setF64(dPhiDxi, 2, 0.0);
  setF64(dPhiDxi, 3, 4.0 * (l0 - l1));
  setF64(dPhiDxi, 4, 4.0 * l2);
  setF64(dPhiDxi, 5, -4.0 * l2);

  setF64(dPhiDeta, 0, -dl0);
  setF64(dPhiDeta, 1, 0.0);
  setF64(dPhiDeta, 2, dl2);
  setF64(dPhiDeta, 3, -4.0 * l1);
  setF64(dPhiDeta, 4, 4.0 * l1);
  setF64(dPhiDeta, 5, 4.0 * (l0 - l2));
}

export function evalP2Edge(t: f64): void {
  const u: f64 = 1.0 - t;
  setF64(psi1D, 0, u * (2.0 * u - 1.0));
  setF64(psi1D, 1, t * (2.0 * t - 1.0));
  setF64(psi1D, 2, 4.0 * t * u);

  setF64(dPsiDt, 0, 4.0 * t - 3.0);
  setF64(dPsiDt, 1, 4.0 * t - 1.0);
  setF64(dPsiDt, 2, 4.0 - 8.0 * t);
}

export function verifyP2Basis(): bool {
  for (let i: i32 = 0; i < TRI_QP; i++) {
    evalP2Triangle(getF64(triXi, i), getF64(triEta, i));
    let s: f64 = 0.0;
    let gx: f64 = 0.0;
    let gy: f64 = 0.0;
    for (let a: i32 = 0; a < 6; a++) {
      s += getF64(phi2D, a);
      gx += getF64(dPhiDxi, a);
      gy += getF64(dPhiDeta, a);
    }
    if (Math.abs(s - 1.0) > 1e-12) return false;
    if (Math.abs(gx) > 1e-12 || Math.abs(gy) > 1e-12) return false;
  }
  for (let i: i32 = 0; i < EDGE_QP; i++) {
    evalP2Edge(getF64(edgeT, i));
    const s: f64 = getF64(psi1D, 0) + getF64(psi1D, 1) + getF64(psi1D, 2);
    const d: f64 = getF64(dPsiDt, 0) + getF64(dPsiDt, 1) + getF64(dPsiDt, 2);
    if (Math.abs(s - 1.0) > 1e-12 || Math.abs(d) > 1e-12) return false;
  }
  return true;
}
