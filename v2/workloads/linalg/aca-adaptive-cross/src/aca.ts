import { evalKernelCol, evalKernelEntry, evalKernelRow, M, N } from "./kernels";

export const MAX_K: i32 = 40;

// Dyadic stack U[k, i] (MAX_K x M) and V[k, j] (MAX_K x N)
const U_STACK: usize = memory.data(40 * 128 * 8);
const V_STACK: usize = memory.data(40 * 128 * 8);

const ROW_BUF: usize = memory.data(128 * 8);
const COL_BUF: usize = memory.data(128 * 8);
const REF_ROW_BUF: usize = memory.data(128 * 8);
const REF_COL_BUF: usize = memory.data(128 * 8);

const USED_ROW: usize = memory.data(128);
const USED_COL: usize = memory.data(128);

export let lastRank: i32 = 0;
export let lastFrobNorm: f64 = 0.0;

@inline
function dotSimd(aPtr: usize, bPtr: usize, len: i32): f64 {
  let acc: v128 = f64x2.splat(0.0);
  for (let i: i32 = 0; i < len; i += 2) {
    const off: usize = <usize>i << 3;
    acc = f64x2.add(acc, f64x2.mul(v128.load(aPtr + off), v128.load(bPtr + off)));
  }
  return f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
}

@inline
function axpySubSimd(dstPtr: usize, vecPtr: usize, alpha: f64, len: i32): void {
  const va: v128 = f64x2.splat(alpha);
  for (let i: i32 = 0; i < len; i += 2) {
    const off: usize = <usize>i << 3;
    const d: v128 = v128.load(dstPtr + off);
    const v: v128 = v128.load(vecPtr + off);
    v128.store(dstPtr + off, f64x2.sub(d, f64x2.mul(va, v)));
  }
}

function evalResidualRow(rowIdx: i32, kind: i32, k: i32, outPtr: usize): void {
  evalKernelRow(rowIdx, kind, outPtr);
  for (let l: i32 = 0; l < k; l++) {
    const uVal: f64 = load<f64>(U_STACK + (<usize>(l * M + rowIdx) << 3));
    const vPtr: usize = V_STACK + (<usize>(l * N) << 3);
    axpySubSimd(outPtr, vPtr, uVal, N);
  }
}

function evalResidualCol(colIdx: i32, kind: i32, k: i32, outPtr: usize): void {
  evalKernelCol(colIdx, kind, outPtr);
  for (let l: i32 = 0; l < k; l++) {
    const vVal: f64 = load<f64>(V_STACK + (<usize>(l * N + colIdx) << 3));
    const uPtr: usize = U_STACK + (<usize>(l * M) << 3);
    axpySubSimd(outPtr, uPtr, vVal, M);
  }
}

function findNextUnused(usedPtr: usize, limit: i32, start: i32): i32 {
  for (let off: i32 = 0; off < limit; off++) {
    const idx: i32 = (start + off) % limit;
    if (load<u8>(usedPtr + <usize>idx) == 0) return idx;
  }
  return -1;
}

function findArgMaxUnused(bufPtr: usize, usedPtr: usize, len: i32): i32 {
  let bestIdx: i32 = -1;
  let bestVal: f64 = -1.0;
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(usedPtr + <usize>i) != 0) continue;
    const v: f64 = Math.abs(load<f64>(bufPtr + (<usize>i << 3)));
    if (v > bestVal) {
      bestVal = v;
      bestIdx = i;
    }
  }
  return bestIdx;
}

// ACA+ (Adaptive Cross Approximation with Reference Row/Column fallback)
export function compressAcaPlus(kind: i32, eps: f64, maxRank: i32): i32 {
  memory.fill(USED_ROW, 0, <usize>M);
  memory.fill(USED_COL, 0, <usize>N);

  let k: i32 = 0;
  let frobSq: f64 = 0.0;
  let iRef: i32 = 0;
  let jRef: i32 = 0;
  const rankCap: i32 = maxRank < MAX_K ? maxRank : MAX_K;

  while (k < rankCap) {
    if (load<u8>(USED_ROW + <usize>iRef) != 0) {
      iRef = findNextUnused(USED_ROW, M, iRef + 1);
      if (iRef < 0) break;
    }
    if (load<u8>(USED_COL + <usize>jRef) != 0) {
      jRef = findNextUnused(USED_COL, N, jRef + 1);
      if (jRef < 0) break;
    }

    // ACA+ step: evaluate reference row and reference column to select stronger pivot axis
    evalResidualRow(iRef, kind, k, REF_ROW_BUF);
    evalResidualCol(jRef, kind, k, REF_COL_BUF);

    const jCand: i32 = findArgMaxUnused(REF_ROW_BUF, USED_COL, N);
    const iCand: i32 = findArgMaxUnused(REF_COL_BUF, USED_ROW, M);
    if (jCand < 0 || iCand < 0) break;

    const rBest: f64 = Math.abs(load<f64>(REF_ROW_BUF + (<usize>jCand << 3)));
    const cBest: f64 = Math.abs(load<f64>(REF_COL_BUF + (<usize>iCand << 3)));
    if (rBest < 1e-15 && cBest < 1e-15) {
      // Mark dead reference row/col and retry another pair
      store<u8>(USED_ROW + <usize>iRef, 1);
      store<u8>(USED_COL + <usize>jRef, 1);
      continue;
    }

    let iStar: i32 = -1;
    let jStar: i32 = -1;

    if (cBest >= rBest) {
      iStar = iCand;
      evalResidualRow(iStar, kind, k, ROW_BUF);
      jStar = findArgMaxUnused(ROW_BUF, USED_COL, N);
      if (jStar < 0) break;
      const pivot: f64 = load<f64>(ROW_BUF + (<usize>jStar << 3));
      if (Math.abs(pivot) < 1e-15) {
        store<u8>(USED_ROW + <usize>iStar, 1);
        continue;
      }
      evalResidualCol(jStar, kind, k, COL_BUF);

      const uPtr: usize = U_STACK + (<usize>(k * M) << 3);
      const vPtr: usize = V_STACK + (<usize>(k * N) << 3);
      const invPivot: v128 = f64x2.splat(1.0 / pivot);
      for (let j: i32 = 0; j < N; j += 2) {
        const off: usize = <usize>j << 3;
        v128.store(vPtr + off, f64x2.mul(v128.load(ROW_BUF + off), invPivot));
      }
      memory.copy(uPtr, COL_BUF, <usize>M << 3);
    } else {
      jStar = jCand;
      evalResidualCol(jStar, kind, k, COL_BUF);
      iStar = findArgMaxUnused(COL_BUF, USED_ROW, M);
      if (iStar < 0) break;
      const pivot: f64 = load<f64>(COL_BUF + (<usize>iStar << 3));
      if (Math.abs(pivot) < 1e-15) {
        store<u8>(USED_COL + <usize>jStar, 1);
        continue;
      }
      evalResidualRow(iStar, kind, k, ROW_BUF);

      const uPtr: usize = U_STACK + (<usize>(k * M) << 3);
      const vPtr: usize = V_STACK + (<usize>(k * N) << 3);
      const invPivot: v128 = f64x2.splat(1.0 / pivot);
      for (let i: i32 = 0; i < M; i += 2) {
        const off: usize = <usize>i << 3;
        v128.store(uPtr + off, f64x2.mul(v128.load(COL_BUF + off), invPivot));
      }
      memory.copy(vPtr, ROW_BUF, <usize>N << 3);
    }

    store<u8>(USED_ROW + <usize>iStar, 1);
    store<u8>(USED_COL + <usize>jStar, 1);
    if (iStar == iRef) iRef = findNextUnused(USED_ROW, M, iRef + 1);
    if (jStar == jRef) jRef = findNextUnused(USED_COL, N, jRef + 1);

    const ukPtr: usize = U_STACK + (<usize>(k * M) << 3);
    const vkPtr: usize = V_STACK + (<usize>(k * N) << 3);
    const ukNorm2: f64 = dotSimd(ukPtr, ukPtr, M);
    const vkNorm2: f64 = dotSimd(vkPtr, vkPtr, N);
    const stepNorm2: f64 = ukNorm2 * vkNorm2;

    let cross: f64 = 0.0;
    for (let l: i32 = 0; l < k; l++) {
      const ulPtr: usize = U_STACK + (<usize>(l * M) << 3);
      const vlPtr: usize = V_STACK + (<usize>(l * N) << 3);
      cross += dotSimd(ukPtr, ulPtr, M) * dotSimd(vkPtr, vlPtr, N);
    }
    frobSq += 2.0 * cross + stepNorm2;
    k++;

    if (stepNorm2 <= (eps * eps) * frobSq) {
      break;
    }
  }

  lastRank = k;
  lastFrobNorm = frobSq > 0.0 ? Math.sqrt(frobSq) : 0.0;
  return k;
}

// Fast O(k * (M + N)) H-matrix matvec: y = U * (V^T * x)
export function acaMatvec(rank: i32, xPtr: usize, yPtr: usize): void {
  memory.fill(yPtr, 0, <usize>M << 3);
  for (let l: i32 = 0; l < rank; l++) {
    const vPtr: usize = V_STACK + (<usize>(l * N) << 3);
    const uPtr: usize = U_STACK + (<usize>(l * M) << 3);
    const alpha: v128 = f64x2.splat(dotSimd(vPtr, xPtr, N));
    for (let i: i32 = 0; i < M; i += 2) {
      const off: usize = <usize>i << 3;
      const cur: v128 = v128.load(yPtr + off);
      v128.store(yPtr + off, f64x2.add(cur, f64x2.mul(alpha, v128.load(uPtr + off))));
    }
  }
}

// Spot-check relative error against exact kernel entries on 16 strided rows without dense allocation
export function spotCheckRelError(kind: i32, rank: i32): f64 {
  let errSq: f64 = 0.0;
  let refSq: f64 = 0.0;
  for (let i: i32 = 0; i < M; i += 8) {
    for (let j: i32 = 0; j < N; j += 4) {
      const exact: f64 = evalKernelEntry(i, j, kind);
      let approx: f64 = 0.0;
      for (let l: i32 = 0; l < rank; l++) {
        approx += load<f64>(U_STACK + (<usize>(l * M + i) << 3))
                * load<f64>(V_STACK + (<usize>(l * N + j) << 3));
      }
      const d: f64 = exact - approx;
      errSq += d * d;
      refSq += exact * exact;
    }
  }
  return refSq > 0.0 ? Math.sqrt(errSq / refSq) : 0.0;
}
