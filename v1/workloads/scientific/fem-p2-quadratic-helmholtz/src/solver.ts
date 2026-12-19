import {
  csrColIdx,
  csrRowPtr,
  csrValIm,
  csrValRe,
  rhsIm,
  rhsRe,
} from "./assembly";
import { addF64, getF64, getI32, setF64 } from "./mem";
import { MAX_NODES, nodeX, nodeY, numNodes, numOuterEdges, outerEdges } from "./mesh";
import { dPsiDt, EDGE_QP, edgeT, edgeW, evalP2Edge, psi1D } from "./quadrature";

export const solRe: usize = memory.data(MAX_NODES * 8);
export const solIm: usize = memory.data(MAX_NODES * 8);

const MAX_M: i32 = 24;
const vRe: usize = memory.data((MAX_M + 1) * MAX_NODES * 8);
const vIm: usize = memory.data((MAX_M + 1) * MAX_NODES * 8);
const zBufRe: usize = memory.data(MAX_NODES * 8);
const zBufIm: usize = memory.data(MAX_NODES * 8);
const wBufRe: usize = memory.data(MAX_NODES * 8);
const wBufIm: usize = memory.data(MAX_NODES * 8);
const invDiagRe: usize = memory.data(MAX_NODES * 8);
const invDiagIm: usize = memory.data(MAX_NODES * 8);

const hRe: usize = memory.data((MAX_M + 1) * MAX_M * 8);
const hIm: usize = memory.data((MAX_M + 1) * MAX_M * 8);
const cs: usize = memory.data(MAX_M * 8);
const snRe: usize = memory.data(MAX_M * 8);
const snIm: usize = memory.data(MAX_M * 8);
const gRe: usize = memory.data((MAX_M + 1) * 8);
const gIm: usize = memory.data((MAX_M + 1) * 8);
const yRe: usize = memory.data(MAX_M * 8);
const yIm: usize = memory.data(MAX_M * 8);

function zcsrmv(xRe: usize, xIm: usize, outRe: usize, outIm: usize): void {
  for (let r: i32 = 0; r < numNodes; r++) {
    let sumRe: f64 = 0.0;
    let sumIm: f64 = 0.0;
    const start: i32 = getI32(csrRowPtr, r);
    const end: i32 = getI32(csrRowPtr, r + 1);
    for (let k: i32 = start; k < end; k++) {
      const c: i32 = getI32(csrColIdx, k);
      const ar: f64 = getF64(csrValRe, k);
      const ai: f64 = getF64(csrValIm, k);
      const xr: f64 = getF64(xRe, c);
      const xi: f64 = getF64(xIm, c);
      sumRe += ar * xr - ai * xi;
      sumIm += ar * xi + ai * xr;
    }
    setF64(outRe, r, sumRe);
    setF64(outIm, r, sumIm);
  }
}

export let lastRelResidual: f64 = 1.0;
export let lastIters: i32 = 0;

export function solveHelmholtzGMRES(maxRestarts: i32, tol: f64): bool {
  for (let r: i32 = 0; r < numNodes; r++) {
    let dr: f64 = 1.0;
    let di: f64 = 0.0;
    const start: i32 = getI32(csrRowPtr, r);
    const end: i32 = getI32(csrRowPtr, r + 1);
    for (let k: i32 = start; k < end; k++) {
      if (getI32(csrColIdx, k) == r) {
        dr = getF64(csrValRe, k);
        di = getF64(csrValIm, k);
        break;
      }
    }
    const mag2: f64 = dr * dr + di * di;
    if (mag2 > 1e-24) {
      setF64(invDiagRe, r, dr / mag2);
      setF64(invDiagIm, r, -di / mag2);
    } else {
      setF64(invDiagRe, r, 1.0);
      setF64(invDiagIm, r, 0.0);
    }
    setF64(solRe, r, 0.0);
    setF64(solIm, r, 0.0);
  }

  let bNorm2: f64 = 0.0;
  for (let i: i32 = 0; i < numNodes; i++) {
    const rr: f64 = getF64(rhsRe, i);
    const ri: f64 = getF64(rhsIm, i);
    bNorm2 += rr * rr + ri * ri;
  }
  const bNorm: f64 = Math.sqrt(bNorm2);
  if (bNorm < 1e-15) {
    lastRelResidual = 0.0;
    lastIters = 0;
    return true;
  }

  lastIters = 0;
  const m: i32 = MAX_M;

  for (let restart: i32 = 0; restart < maxRestarts; restart++) {
    zcsrmv(solRe, solIm, wBufRe, wBufIm);
    let rNorm2: f64 = 0.0;
    for (let i: i32 = 0; i < numNodes; i++) {
      const rr: f64 = getF64(rhsRe, i) - getF64(wBufRe, i);
      const ri: f64 = getF64(rhsIm, i) - getF64(wBufIm, i);
      setF64(zBufRe, i, rr);
      setF64(zBufIm, i, ri);
      rNorm2 += rr * rr + ri * ri;
    }
    const beta: f64 = Math.sqrt(rNorm2);
    lastRelResidual = beta / bNorm;
    if (lastRelResidual <= tol) return true;

    const invBeta: f64 = 1.0 / beta;
    for (let i: i32 = 0; i < numNodes; i++) {
      setF64(vRe, i, getF64(zBufRe, i) * invBeta);
      setF64(vIm, i, getF64(zBufIm, i) * invBeta);
    }

    for (let j: i32 = 0; j <= m; j++) {
      setF64(gRe, j, 0.0);
      setF64(gIm, j, 0.0);
    }
    setF64(gRe, 0, beta);

    let kUsed: i32 = 0;
    for (let j: i32 = 0; j < m; j++) {
      lastIters++;
      const vjOff: i32 = j * MAX_NODES;
      for (let i: i32 = 0; i < numNodes; i++) {
        const vr: f64 = getF64(vRe, vjOff + i);
        const vi: f64 = getF64(vIm, vjOff + i);
        const dr: f64 = getF64(invDiagRe, i);
        const di: f64 = getF64(invDiagIm, i);
        setF64(zBufRe, i, dr * vr - di * vi);
        setF64(zBufIm, i, dr * vi + di * vr);
      }
      zcsrmv(zBufRe, zBufIm, wBufRe, wBufIm);

      for (let i: i32 = 0; i <= j; i++) {
        const viOff: i32 = i * MAX_NODES;
        let dotRe: f64 = 0.0;
        let dotIm: f64 = 0.0;
        for (let p: i32 = 0; p < numNodes; p++) {
          const wr: f64 = getF64(wBufRe, p);
          const wi: f64 = getF64(wBufIm, p);
          const vr: f64 = getF64(vRe, viOff + p);
          const vi: f64 = getF64(vIm, viOff + p);
          dotRe += wr * vr + wi * vi;
          dotIm += wi * vr - wr * vi;
        }
        const hIdx: i32 = i * m + j;
        setF64(hRe, hIdx, dotRe);
        setF64(hIm, hIdx, dotIm);
        for (let p: i32 = 0; p < numNodes; p++) {
          const vr: f64 = getF64(vRe, viOff + p);
          const vi: f64 = getF64(vIm, viOff + p);
          addF64(wBufRe, p, -(dotRe * vr - dotIm * vi));
          addF64(wBufIm, p, -(dotRe * vi + dotIm * vr));
        }
      }

      let wNorm2: f64 = 0.0;
      for (let p: i32 = 0; p < numNodes; p++) {
        const wr: f64 = getF64(wBufRe, p);
        const wi: f64 = getF64(wBufIm, p);
        wNorm2 += wr * wr + wi * wi;
      }
      const wNorm: f64 = Math.sqrt(wNorm2);
      setF64(hRe, (j + 1) * m + j, wNorm);
      setF64(hIm, (j + 1) * m + j, 0.0);

      if (wNorm > 1e-15) {
        const invW: f64 = 1.0 / wNorm;
        const vj1Off: i32 = (j + 1) * MAX_NODES;
        for (let p: i32 = 0; p < numNodes; p++) {
          setF64(vRe, vj1Off + p, getF64(wBufRe, p) * invW);
          setF64(vIm, vj1Off + p, getF64(wBufIm, p) * invW);
        }
      }

      for (let i: i32 = 0; i < j; i++) {
        const idx0: i32 = i * m + j;
        const idx1: i32 = (i + 1) * m + j;
        const hr0: f64 = getF64(hRe, idx0);
        const hi0: f64 = getF64(hIm, idx0);
        const hr1: f64 = getF64(hRe, idx1);
        const hi1: f64 = getF64(hIm, idx1);
        const c: f64 = getF64(cs, i);
        const sr: f64 = getF64(snRe, i);
        const si: f64 = getF64(snIm, i);
        setF64(hRe, idx0, c * hr0 + sr * hr1 + si * hi1);
        setF64(hIm, idx0, c * hi0 + sr * hi1 - si * hr1);
        setF64(hRe, idx1, -sr * hr0 + si * hi0 + c * hr1);
        setF64(hIm, idx1, -sr * hi0 - si * hr0 + c * hi1);
      }

      const diagIdx: i32 = j * m + j;
      const subIdx: i32 = (j + 1) * m + j;
      const dr: f64 = getF64(hRe, diagIdx);
      const di: f64 = getF64(hIm, diagIdx);
      const srVal: f64 = getF64(hRe, subIdx);
      const dMag: f64 = Math.sqrt(dr * dr + di * di);
      const rMag: f64 = Math.sqrt(dMag * dMag + srVal * srVal);

      if (rMag < 1e-18) {
        setF64(cs, j, 1.0);
        setF64(snRe, j, 0.0);
        setF64(snIm, j, 0.0);
      } else {
        const c: f64 = dMag / rMag;
        let sRe: f64 = 0.0;
        let sIm: f64 = 0.0;
        if (dMag > 1e-18) {
          const invDr: f64 = 1.0 / (rMag * dMag);
          sRe = srVal * dr * invDr;
          sIm = -srVal * di * invDr;
          setF64(hRe, diagIdx, rMag * (dr / dMag));
          setF64(hIm, diagIdx, rMag * (di / dMag));
        } else {
          sRe = 1.0;
          sIm = 0.0;
          setF64(hRe, diagIdx, rMag);
          setF64(hIm, diagIdx, 0.0);
        }
        setF64(cs, j, c);
        setF64(snRe, j, sRe);
        setF64(snIm, j, sIm);
        setF64(hRe, subIdx, 0.0);
        setF64(hIm, subIdx, 0.0);

        const gjr: f64 = getF64(gRe, j);
        const gji: f64 = getF64(gIm, j);
        setF64(gRe, j, c * gjr);
        setF64(gIm, j, c * gji);
        setF64(gRe, j + 1, -sRe * gjr + sIm * gji);
        setF64(gIm, j + 1, -sRe * gji - sIm * gjr);
      }

      kUsed = j + 1;
      const gNextRe: f64 = getF64(gRe, j + 1);
      const gNextIm: f64 = getF64(gIm, j + 1);
      const estRes: f64 = Math.sqrt(gNextRe * gNextRe + gNextIm * gNextIm);
      if (estRes / bNorm <= tol) break;
    }

    for (let i: i32 = kUsed - 1; i >= 0; i--) {
      let sumRe: f64 = getF64(gRe, i);
      let sumIm: f64 = getF64(gIm, i);
      for (let j: i32 = i + 1; j < kUsed; j++) {
        const hIdx: i32 = i * m + j;
        const hr: f64 = getF64(hRe, hIdx);
        const hi: f64 = getF64(hIm, hIdx);
        const yjr: f64 = getF64(yRe, j);
        const yji: f64 = getF64(yIm, j);
        sumRe -= hr * yjr - hi * yji;
        sumIm -= hr * yji + hi * yjr;
      }
      const dIdx: i32 = i * m + i;
      const dr: f64 = getF64(hRe, dIdx);
      const di: f64 = getF64(hIm, dIdx);
      const mag2: f64 = dr * dr + di * di;
      if (mag2 > 1e-24) {
        setF64(yRe, i, (sumRe * dr + sumIm * di) / mag2);
        setF64(yIm, i, (sumIm * dr - sumRe * di) / mag2);
      } else {
        setF64(yRe, i, 0.0);
        setF64(yIm, i, 0.0);
      }
    }

    for (let p: i32 = 0; p < numNodes; p++) {
      setF64(zBufRe, p, 0.0);
      setF64(zBufIm, p, 0.0);
    }
    for (let j: i32 = 0; j < kUsed; j++) {
      const yr: f64 = getF64(yRe, j);
      const yi: f64 = getF64(yIm, j);
      const vjOff: i32 = j * MAX_NODES;
      for (let p: i32 = 0; p < numNodes; p++) {
        const vr: f64 = getF64(vRe, vjOff + p);
        const vi: f64 = getF64(vIm, vjOff + p);
        addF64(zBufRe, p, yr * vr - yi * vi);
        addF64(zBufIm, p, yr * vi + yi * vr);
      }
    }
    for (let p: i32 = 0; p < numNodes; p++) {
      const zr: f64 = getF64(zBufRe, p);
      const zi: f64 = getF64(zBufIm, p);
      const dr: f64 = getF64(invDiagRe, p);
      const di: f64 = getF64(invDiagIm, p);
      addF64(solRe, p, dr * zr - di * zi);
      addF64(solIm, p, dr * zi + di * zr);
    }
  }

  zcsrmv(solRe, solIm, wBufRe, wBufIm);
  let rNorm2: f64 = 0.0;
  for (let i: i32 = 0; i < numNodes; i++) {
    const rr: f64 = getF64(rhsRe, i) - getF64(wBufRe, i);
    const ri: f64 = getF64(rhsIm, i) - getF64(wBufIm, i);
    rNorm2 += rr * rr + ri * ri;
  }
  lastRelResidual = Math.sqrt(rNorm2) / bNorm;
  return lastRelResidual <= tol * 10.0;
}

export function computeOuterEnergyAndFarField(
  kWave: f64,
  thetaObs: f64,
  outFlux: usize
): void {
  const ox: f64 = Math.cos(thetaObs);
  const oy: f64 = Math.sin(thetaObs);
  let flux: f64 = 0.0;
  let ffRe: f64 = 0.0;
  let ffIm: f64 = 0.0;

  for (let ei: i32 = 0; ei < numOuterEdges; ei++) {
    const base: i32 = ei * 3;
    const n0: i32 = getI32(outerEdges, base + 0);
    const n1: i32 = getI32(outerEdges, base + 1);
    const n2: i32 = getI32(outerEdges, base + 2);
    for (let qp: i32 = 0; qp < EDGE_QP; qp++) {
      evalP2Edge(getF64(edgeT, qp));
      const p0: f64 = getF64(psi1D, 0);
      const p1: f64 = getF64(psi1D, 1);
      const p2: f64 = getF64(psi1D, 2);
      const x: f64 = getF64(nodeX, n0) * p0 + getF64(nodeX, n1) * p1 + getF64(nodeX, n2) * p2;
      const y: f64 = getF64(nodeY, n0) * p0 + getF64(nodeY, n1) * p1 + getF64(nodeY, n2) * p2;
      const dxdt: f64 =
        getF64(nodeX, n0) * getF64(dPsiDt, 0) +
        getF64(nodeX, n1) * getF64(dPsiDt, 1) +
        getF64(nodeX, n2) * getF64(dPsiDt, 2);
      const dydt: f64 =
        getF64(nodeY, n0) * getF64(dPsiDt, 0) +
        getF64(nodeY, n1) * getF64(dPsiDt, 1) +
        getF64(nodeY, n2) * getF64(dPsiDt, 2);
      const ds: f64 = Math.sqrt(dxdt * dxdt + dydt * dydt);
      const ur: f64 = getF64(solRe, n0) * p0 + getF64(solRe, n1) * p1 + getF64(solRe, n2) * p2;
      const ui: f64 = getF64(solIm, n0) * p0 + getF64(solIm, n1) * p1 + getF64(solIm, n2) * p2;
      const wDs: f64 = getF64(edgeW, qp) * ds;

      flux += kWave * (ur * ur + ui * ui) * wDs;

      const nx: f64 = dydt / ds;
      const ny: f64 = -dxdt / ds;
      const nDotO: f64 = nx * ox + ny * oy;
      const phase: f64 = -kWave * (ox * x + oy * y);
      const er: f64 = Math.cos(phase);
      const eiVal: f64 = Math.sin(phase);
      const cVal: f64 = kWave * (1.0 + nDotO) * wDs;
      const vr: f64 = -cVal * ui;
      const vi: f64 = cVal * ur;
      ffRe += vr * er - vi * eiVal;
      ffIm += vr * eiVal + vi * er;
    }
  }
  setF64(outFlux, 0, flux);
  setF64(outFlux, 1, ffRe);
  setF64(outFlux, 2, ffIm);
}
