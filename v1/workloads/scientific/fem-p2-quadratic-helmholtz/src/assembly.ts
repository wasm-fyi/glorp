import { addF64, getF64, getI32, getU8, setF64, setI32 } from "./mem";
import {
  innerEdges,
  MAX_NODES,
  meshOuterR,
  nodeIsInner,
  nodeX,
  nodeY,
  numInnerEdges,
  numNodes,
  numOuterEdges,
  numTris,
  outerEdges,
  triNodes,
} from "./mesh";
import {
  dPhiDeta,
  dPhiDxi,
  dPsiDt,
  EDGE_QP,
  edgeT,
  edgeW,
  evalP2Edge,
  evalP2Triangle,
  phi2D,
  psi1D,
  TRI_QP,
  triEta,
  triW,
  triXi,
} from "./quadrature";

export const MAX_NNZ: i32 = 24000;

export const csrRowPtr: usize = memory.data((MAX_NODES + 1) * 4);
export const csrColIdx: usize = memory.data(MAX_NNZ * 4);
export const csrValRe: usize = memory.data(MAX_NNZ * 8);
export const csrValIm: usize = memory.data(MAX_NNZ * 8);
export const rhsRe: usize = memory.data(MAX_NODES * 8);
export const rhsIm: usize = memory.data(MAX_NODES * 8);

const MAX_TEMP_ENTRIES: i32 = 40000;
const rowHead: usize = memory.data(MAX_NODES * 4);
const entryCol: usize = memory.data(MAX_TEMP_ENTRIES * 4);
const entryNext: usize = memory.data(MAX_TEMP_ENTRIES * 4);
const rowScratch: usize = memory.data(128 * 4);
const gPhiX: usize = memory.data(6 * 8);
const gPhiY: usize = memory.data(6 * 8);

export let csrNnz: i32 = 0;

function addSparsityEdge(r: i32, c: i32, count: i32): i32 {
  let cur: i32 = getI32(rowHead, r);
  while (cur != -1) {
    if (getI32(entryCol, cur) == c) return count;
    cur = getI32(entryNext, cur);
  }
  setI32(entryCol, count, c);
  setI32(entryNext, count, getI32(rowHead, r));
  setI32(rowHead, r, count);
  return count + 1;
}

export function buildCsrPattern(): bool {
  for (let i: i32 = 0; i < numNodes; i++) {
    setI32(rowHead, i, -1);
  }
  let count: i32 = 0;
  for (let e: i32 = 0; e < numTris; e++) {
    const base: i32 = e * 6;
    for (let a: i32 = 0; a < 6; a++) {
      const r: i32 = getI32(triNodes, base + a);
      for (let b: i32 = 0; b < 6; b++) {
        const c: i32 = getI32(triNodes, base + b);
        if (count >= MAX_TEMP_ENTRIES) return false;
        count = addSparsityEdge(r, c, count);
      }
    }
  }

  let nnz: i32 = 0;
  setI32(csrRowPtr, 0, 0);
  for (let r: i32 = 0; r < numNodes; r++) {
    let k: i32 = 0;
    let cur: i32 = getI32(rowHead, r);
    while (cur != -1) {
      setI32(rowScratch, k++, getI32(entryCol, cur));
      cur = getI32(entryNext, cur);
    }
    for (let i: i32 = 1; i < k; i++) {
      const key: i32 = getI32(rowScratch, i);
      let j: i32 = i - 1;
      while (j >= 0 && getI32(rowScratch, j) > key) {
        setI32(rowScratch, j + 1, getI32(rowScratch, j));
        j--;
      }
      setI32(rowScratch, j + 1, key);
    }
    if (nnz + k > MAX_NNZ) return false;
    for (let i: i32 = 0; i < k; i++) {
      setI32(csrColIdx, nnz, getI32(rowScratch, i));
      setF64(csrValRe, nnz, 0.0);
      setF64(csrValIm, nnz, 0.0);
      nnz++;
    }
    setI32(csrRowPtr, r + 1, nnz);
  }
  csrNnz = nnz;
  return true;
}

@inline
function findCsrIndex(r: i32, c: i32): i32 {
  let lo: i32 = getI32(csrRowPtr, r);
  let hi: i32 = getI32(csrRowPtr, r + 1) - 1;
  while (lo <= hi) {
    const mid: i32 = (lo + hi) >>> 1;
    const mc: i32 = getI32(csrColIdx, mid);
    if (mc == c) return mid;
    if (mc < c) lo = mid + 1;
    else hi = mid - 1;
  }
  return -1;
}

@inline
function addCsrEntry(r: i32, c: i32, re: f64, im: f64): void {
  const idx: i32 = findCsrIndex(r, c);
  if (idx >= 0) {
    addF64(csrValRe, idx, re);
    addF64(csrValIm, idx, im);
  }
}

export function assembleHelmholtzSystem(
  kWave: f64,
  thetaInc: f64,
  bcType: i32
): void {
  for (let i: i32 = 0; i < csrNnz; i++) {
    setF64(csrValRe, i, 0.0);
    setF64(csrValIm, i, 0.0);
  }
  for (let i: i32 = 0; i < numNodes; i++) {
    setF64(rhsRe, i, 0.0);
    setF64(rhsIm, i, 0.0);
  }

  const k2: f64 = kWave * kWave;
  const dirX: f64 = Math.cos(thetaInc);
  const dirY: f64 = Math.sin(thetaInc);

  for (let e: i32 = 0; e < numTris; e++) {
    const base: i32 = e * 6;
    for (let qp: i32 = 0; qp < TRI_QP; qp++) {
      evalP2Triangle(getF64(triXi, qp), getF64(triEta, qp));
      let dxDxi: f64 = 0.0;
      let dxDeta: f64 = 0.0;
      let dyDxi: f64 = 0.0;
      let dyDeta: f64 = 0.0;
      for (let a: i32 = 0; a < 6; a++) {
        const nid: i32 = getI32(triNodes, base + a);
        const x: f64 = getF64(nodeX, nid);
        const y: f64 = getF64(nodeY, nid);
        dxDxi += x * getF64(dPhiDxi, a);
        dxDeta += x * getF64(dPhiDeta, a);
        dyDxi += y * getF64(dPhiDxi, a);
        dyDeta += y * getF64(dPhiDeta, a);
      }
      const detJ: f64 = dxDxi * dyDeta - dxDeta * dyDxi;
      const invDet: f64 = 1.0 / detJ;
      const j00: f64 = dyDeta * invDet;
      const j01: f64 = -dyDxi * invDet;
      const j10: f64 = -dxDeta * invDet;
      const j11: f64 = dxDxi * invDet;

      for (let a: i32 = 0; a < 6; a++) {
        const dxi: f64 = getF64(dPhiDxi, a);
        const deta: f64 = getF64(dPhiDeta, a);
        setF64(gPhiX, a, j00 * dxi + j01 * deta);
        setF64(gPhiY, a, j10 * dxi + j11 * deta);
      }

      const wDet: f64 = getF64(triW, qp) * detJ;
      for (let a: i32 = 0; a < 6; a++) {
        const r: i32 = getI32(triNodes, base + a);
        const gax: f64 = getF64(gPhiX, a);
        const gay: f64 = getF64(gPhiY, a);
        const pa: f64 = getF64(phi2D, a);
        for (let b: i32 = 0; b < 6; b++) {
          const c: i32 = getI32(triNodes, base + b);
          const stiff: f64 = gax * getF64(gPhiX, b) + gay * getF64(gPhiY, b);
          const mass: f64 = pa * getF64(phi2D, b);
          addCsrEntry(r, c, wDet * (stiff - k2 * mass), 0.0);
        }
      }
    }
  }

  const rOut: f64 = meshOuterR;
  const invR: f64 = 1.0 / rOut;
  const denom: f64 = invR * invR + k2;
  const invBRe: f64 = invR / denom;
  const invBIm: f64 = kWave / denom;

  const alphaRe: f64 = 0.5 * invR - (0.125 * invR * invR) * invBRe;
  const alphaIm: f64 = -kWave - (0.125 * invR * invR) * invBIm;
  const gammaRe: f64 = 0.5 * invBRe;
  const gammaIm: f64 = 0.5 * invBIm;

  for (let ei: i32 = 0; ei < numOuterEdges; ei++) {
    const base: i32 = ei * 3;
    const n0: i32 = getI32(outerEdges, base + 0);
    const n1: i32 = getI32(outerEdges, base + 1);
    const n2: i32 = getI32(outerEdges, base + 2);
    for (let qp: i32 = 0; qp < EDGE_QP; qp++) {
      evalP2Edge(getF64(edgeT, qp));
      const dxdt: f64 =
        getF64(nodeX, n0) * getF64(dPsiDt, 0) +
        getF64(nodeX, n1) * getF64(dPsiDt, 1) +
        getF64(nodeX, n2) * getF64(dPsiDt, 2);
      const dydt: f64 =
        getF64(nodeY, n0) * getF64(dPsiDt, 0) +
        getF64(nodeY, n1) * getF64(dPsiDt, 1) +
        getF64(nodeY, n2) * getF64(dPsiDt, 2);
      const ds: f64 = Math.sqrt(dxdt * dxdt + dydt * dydt);
      const invDs: f64 = 1.0 / ds;
      const wDs: f64 = getF64(edgeW, qp) * ds;

      for (let a: i32 = 0; a < 3; a++) {
        const ra: i32 = getI32(outerEdges, base + a);
        const pa: f64 = getF64(psi1D, a);
        const dpa: f64 = getF64(dPsiDt, a) * invDs;
        for (let b: i32 = 0; b < 3; b++) {
          const cb: i32 = getI32(outerEdges, base + b);
          const pp: f64 = pa * getF64(psi1D, b) * wDs;
          const dd: f64 = dpa * (getF64(dPsiDt, b) * invDs) * wDs;
          addCsrEntry(
            ra,
            cb,
            alphaRe * pp + gammaRe * dd,
            alphaIm * pp + gammaIm * dd
          );
        }
      }
    }
  }

  if (bcType == 0) {
    for (let ei: i32 = 0; ei < numInnerEdges; ei++) {
      const base: i32 = ei * 3;
      const n0: i32 = getI32(innerEdges, base + 0);
      const n1: i32 = getI32(innerEdges, base + 1);
      const n2: i32 = getI32(innerEdges, base + 2);
      for (let qp: i32 = 0; qp < EDGE_QP; qp++) {
        evalP2Edge(getF64(edgeT, qp));
        const x: f64 =
          getF64(nodeX, n0) * getF64(psi1D, 0) +
          getF64(nodeX, n1) * getF64(psi1D, 1) +
          getF64(nodeX, n2) * getF64(psi1D, 2);
        const y: f64 =
          getF64(nodeY, n0) * getF64(psi1D, 0) +
          getF64(nodeY, n1) * getF64(psi1D, 1) +
          getF64(nodeY, n2) * getF64(psi1D, 2);
        const dxdt: f64 =
          getF64(nodeX, n0) * getF64(dPsiDt, 0) +
          getF64(nodeX, n1) * getF64(dPsiDt, 1) +
          getF64(nodeX, n2) * getF64(dPsiDt, 2);
        const dydt: f64 =
          getF64(nodeY, n0) * getF64(dPsiDt, 0) +
          getF64(nodeY, n1) * getF64(dPsiDt, 1) +
          getF64(nodeY, n2) * getF64(dPsiDt, 2);
        const ds: f64 = Math.sqrt(dxdt * dxdt + dydt * dydt);
        const nx: f64 = -dydt / ds;
        const ny: f64 = dxdt / ds;
        const kDotN: f64 = kWave * (dirX * nx + dirY * ny);
        const phase: f64 = kWave * (dirX * x + dirY * y);
        const srcRe: f64 = kDotN * Math.sin(phase);
        const srcIm: f64 = -kDotN * Math.cos(phase);
        const wDs: f64 = getF64(edgeW, qp) * ds;
        for (let a: i32 = 0; a < 3; a++) {
          const nid: i32 = getI32(innerEdges, base + a);
          const p: f64 = getF64(psi1D, a);
          addF64(rhsRe, nid, wDs * p * srcRe);
          addF64(rhsIm, nid, wDs * p * srcIm);
        }
      }
    }
  } else {
    for (let i: i32 = 0; i < numNodes; i++) {
      if (getU8(nodeIsInner, i) != 0) {
        const start: i32 = getI32(csrRowPtr, i);
        const end: i32 = getI32(csrRowPtr, i + 1);
        for (let k: i32 = start; k < end; k++) {
          if (getI32(csrColIdx, k) == i) {
            setF64(csrValRe, k, 1.0);
            setF64(csrValIm, k, 0.0);
          } else {
            setF64(csrValRe, k, 0.0);
            setF64(csrValIm, k, 0.0);
          }
        }
        const phase: f64 = kWave * (dirX * getF64(nodeX, i) + dirY * getF64(nodeY, i));
        setF64(rhsRe, i, -Math.cos(phase));
        setF64(rhsIm, i, -Math.sin(phase));
      }
    }
  }
}
