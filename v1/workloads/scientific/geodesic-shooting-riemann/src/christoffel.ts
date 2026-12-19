import { getF64, setF64 } from "./mem";
import { evalMetric, invertMetric } from "./metric";

const FD_H: f64 = 1e-4;
const JAC_FD_H: f64 = 2e-4;

const gBuf: usize = memory.data(9 * 8);
const gInvBuf: usize = memory.data(9 * 8);
const gPlus: usize = memory.data(9 * 8);
const gMinus: usize = memory.data(9 * 8);
const xPert: usize = memory.data(3 * 8);
// dg[k * 9 + i * dim + j] = d(g_{ij}) / dx^k
const dgBuf: usize = memory.data(3 * 9 * 8);

const gammaPlus: usize = memory.data(27 * 8);
const gammaMinus: usize = memory.data(27 * 8);

// Compute Christoffel symbols of the second kind: Gamma^k_{ij}
// Stored as outGamma[(k * dim + i) * dim + j] (max 27 entries)
export function computeChristoffel(manifold: i32, dim: i32, xBuf: usize, outGamma: usize): void {
  evalMetric(manifold, dim, xBuf, gBuf);
  invertMetric(dim, gBuf, gInvBuf);

  for (let d: i32 = 0; d < dim; d++) {
    setF64(xPert, d, getF64(xBuf, d));
  }

  const inv2H: f64 = 0.5 / FD_H;
  for (let k: i32 = 0; k < dim; k++) {
    const xk: f64 = getF64(xBuf, k);
    setF64(xPert, k, xk + FD_H);
    evalMetric(manifold, dim, xPert, gPlus);
    setF64(xPert, k, xk - FD_H);
    evalMetric(manifold, dim, xPert, gMinus);
    setF64(xPert, k, xk);

    const kOff: i32 = k * 9;
    for (let idx: i32 = 0; idx < dim * dim; idx++) {
      setF64(dgBuf, kOff + idx, (getF64(gPlus, idx) - getF64(gMinus, idx)) * inv2H);
    }
  }

  for (let k: i32 = 0; k < dim; k++) {
    for (let i: i32 = 0; i < dim; i++) {
      for (let j: i32 = i; j < dim; j++) {
        let sum: f64 = 0.0;
        for (let l: i32 = 0; l < dim; l++) {
          const gkl: f64 = getF64(gInvBuf, k * dim + l);
          const d_i_jl: f64 = getF64(dgBuf, i * 9 + j * dim + l);
          const d_j_il: f64 = getF64(dgBuf, j * 9 + i * dim + l);
          const d_l_ij: f64 = getF64(dgBuf, l * 9 + i * dim + j);
          sum += 0.5 * gkl * (d_i_jl + d_j_il - d_l_ij);
        }
        setF64(outGamma, (k * dim + i) * dim + j, sum);
        setF64(outGamma, (k * dim + j) * dim + i, sum);
      }
    }
  }
}

// Compute Gamma^k_{ij} and partial derivatives d(Gamma^k_{ij}) / dx^m
// outDGamma[(m * 27) + (k * dim + i) * dim + j]
export function computeChristoffelAndDerivs(
  manifold: i32,
  dim: i32,
  xBuf: usize,
  outGamma: usize,
  outDGamma: usize
): void {
  computeChristoffel(manifold, dim, xBuf, outGamma);

  for (let d: i32 = 0; d < dim; d++) {
    setF64(xPert, d, getF64(xBuf, d));
  }

  const nComp: i32 = dim * dim * dim;
  const inv2H: f64 = 0.5 / JAC_FD_H;

  for (let m: i32 = 0; m < dim; m++) {
    const xm: f64 = getF64(xBuf, m);
    setF64(xPert, m, xm + JAC_FD_H);
    computeChristoffel(manifold, dim, xPert, gammaPlus);
    setF64(xPert, m, xm - JAC_FD_H);
    computeChristoffel(manifold, dim, xPert, gammaMinus);
    setF64(xPert, m, xm);

    const mOff: i32 = m * 27;
    for (let idx: i32 = 0; idx < nComp; idx++) {
      setF64(
        outDGamma,
        mOff + idx,
        (getF64(gammaPlus, idx) - getF64(gammaMinus, idx)) * inv2H
      );
    }
  }
}
