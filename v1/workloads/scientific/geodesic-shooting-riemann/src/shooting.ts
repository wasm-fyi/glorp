import { integrateExpMap, MAX_STATE } from "./integrator";
import { getF64, setF64 } from "./mem";

const stateBuf: usize = memory.data(MAX_STATE * 8);
const candV: usize = memory.data(3 * 8);
const candState: usize = memory.data(MAX_STATE * 8);
const errVec: usize = memory.data(3 * 8);
const deltaV: usize = memory.data(3 * 8);
const matA: usize = memory.data(9 * 8);

function solveLinearSmall(dim: i32, aBuf: usize, bBuf: usize, xBuf: usize): bool {
  for (let col: i32 = 0; col < dim; col++) {
    let pivRow: i32 = col;
    let pivVal: f64 = Math.abs(getF64(aBuf, col * dim + col));
    for (let r: i32 = col + 1; r < dim; r++) {
      const v: f64 = Math.abs(getF64(aBuf, r * dim + col));
      if (v > pivVal) {
        pivVal = v;
        pivRow = r;
      }
    }
    if (pivVal < 1e-12) return false;
    if (pivRow != col) {
      for (let c: i32 = col; c < dim; c++) {
        const t: f64 = getF64(aBuf, col * dim + c);
        setF64(aBuf, col * dim + c, getF64(aBuf, pivRow * dim + c));
        setF64(aBuf, pivRow * dim + c, t);
      }
      const tb: f64 = getF64(bBuf, col);
      setF64(bBuf, col, getF64(bBuf, pivRow));
      setF64(bBuf, pivRow, tb);
    }
    const diag: f64 = getF64(aBuf, col * dim + col);
    for (let r: i32 = col + 1; r < dim; r++) {
      const f: f64 = getF64(aBuf, r * dim + col) / diag;
      for (let c: i32 = col; c < dim; c++) {
        setF64(aBuf, r * dim + c, getF64(aBuf, r * dim + c) - f * getF64(aBuf, col * dim + c));
      }
      setF64(bBuf, r, getF64(bBuf, r) - f * getF64(bBuf, col));
    }
  }

  for (let i: i32 = dim - 1; i >= 0; i--) {
    let s: f64 = getF64(bBuf, i);
    for (let c: i32 = i + 1; c < dim; c++) {
      s -= getF64(aBuf, i * dim + c) * getF64(xBuf, c);
    }
    setF64(xBuf, i, s / getF64(aBuf, i * dim + i));
  }
  return true;
}

export let lastShootResidual: f64 = 1.0;
export let lastShootIters: i32 = 0;

// Solve exp_p(v0) = q via damped Newton-Raphson using Jacobi matrix J(1)
export function solveGeodesicBVP(
  manifold: i32,
  dim: i32,
  pBuf: usize,
  qBuf: usize,
  v0Out: usize,
  nSteps: i32
): bool {
  for (let i: i32 = 0; i < dim; i++) {
    setF64(v0Out, i, getF64(qBuf, i) - getF64(pBuf, i));
  }

  const jOff: i32 = 2 * dim;
  lastShootIters = 0;

  for (let iter: i32 = 0; iter < 16; iter++) {
    lastShootIters = iter + 1;
    integrateExpMap(manifold, dim, pBuf, v0Out, nSteps, stateBuf);

    let err2: f64 = 0.0;
    for (let i: i32 = 0; i < dim; i++) {
      const e: f64 = getF64(stateBuf, i) - getF64(qBuf, i);
      setF64(errVec, i, -e);
      err2 += e * e;
    }
    const errNorm: f64 = Math.sqrt(err2);
    lastShootResidual = errNorm;
    if (errNorm < 1e-9) return true;

    for (let i: i32 = 0; i < dim * dim; i++) {
      setF64(matA, i, getF64(stateBuf, jOff + i));
    }

    if (!solveLinearSmall(dim, matA, errVec, deltaV)) {
      return false;
    }

    // Backtracking line search
    let alpha: f64 = 1.0;
    let accepted: bool = false;
    for (let ls: i32 = 0; ls < 8; ls++) {
      for (let i: i32 = 0; i < dim; i++) {
        setF64(candV, i, getF64(v0Out, i) + alpha * getF64(deltaV, i));
      }
      integrateExpMap(manifold, dim, pBuf, candV, nSteps, candState);
      let cErr2: f64 = 0.0;
      for (let i: i32 = 0; i < dim; i++) {
        const e: f64 = getF64(candState, i) - getF64(qBuf, i);
        cErr2 += e * e;
      }
      if (cErr2 < err2 || Math.sqrt(cErr2) < 1e-9) {
        for (let i: i32 = 0; i < dim; i++) {
          setF64(v0Out, i, getF64(candV, i));
        }
        lastShootResidual = Math.sqrt(cErr2);
        accepted = true;
        break;
      }
      alpha *= 0.5;
    }
    if (!accepted) break;
  }

  return lastShootResidual < 1e-7;
}
