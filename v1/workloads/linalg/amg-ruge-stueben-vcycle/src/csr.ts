// Compressed Sparse Row (CSR) matrix storage, SpMV, Transpose, and Gustavson SpGEMM

import {
  arenaAllocF64,
  arenaAllocI32,
  arenaMark,
  arenaRewind,
  fillI32,
  zeroF64,
  zeroI32
} from "./arena";

const MAX_CSR: i32 = 96;

// Flat descriptor tables in static linear memory (zero managed GC objects)
const metaRows = memory.data(MAX_CSR * 4);
const metaCols = memory.data(MAX_CSR * 4);
const metaNnz = memory.data(MAX_CSR * 4);
const metaRowPtr = memory.data(MAX_CSR * 4);
const metaColIdx = memory.data(MAX_CSR * 4);
const metaVal = memory.data(MAX_CSR * 4);
const metaDiagInv = memory.data(MAX_CSR * 4);

let csrCount: i32 = 0;

export function csrResetPool(): void {
  csrCount = 0;
}

@inline
export function csrRows(id: i32): i32 {
  return load<i32>(metaRows + ((<usize>id) << 2));
}

@inline
export function csrCols(id: i32): i32 {
  return load<i32>(metaCols + ((<usize>id) << 2));
}

@inline
export function csrNnz(id: i32): i32 {
  return load<i32>(metaNnz + ((<usize>id) << 2));
}

@inline
export function csrRowPtr(id: i32): usize {
  return <usize>load<u32>(metaRowPtr + ((<usize>id) << 2));
}

@inline
export function csrColIdx(id: i32): usize {
  return <usize>load<u32>(metaColIdx + ((<usize>id) << 2));
}

@inline
export function csrVal(id: i32): usize {
  return <usize>load<u32>(metaVal + ((<usize>id) << 2));
}

@inline
export function csrDiagInv(id: i32): usize {
  return <usize>load<u32>(metaDiagInv + ((<usize>id) << 2));
}

export function csrAlloc(nrows: i32, ncols: i32, nnz: i32): i32 {
  const id = csrCount;
  if (id >= MAX_CSR) unreachable();
  csrCount = id + 1;

  const rp = arenaAllocI32(nrows + 1);
  const ci = arenaAllocI32(nnz > 0 ? nnz : 1);
  const vl = arenaAllocF64(nnz > 0 ? nnz : 1);
  const di = arenaAllocF64(nrows > 0 ? nrows : 1);

  const off = (<usize>id) << 2;
  store<i32>(metaRows + off, nrows);
  store<i32>(metaCols + off, ncols);
  store<i32>(metaNnz + off, nnz);
  store<u32>(metaRowPtr + off, <u32>rp);
  store<u32>(metaColIdx + off, <u32>ci);
  store<u32>(metaVal + off, <u32>vl);
  store<u32>(metaDiagInv + off, <u32>di);
  return id;
}

export function csrSetNnz(id: i32, nnz: i32): void {
  store<i32>(metaNnz + ((<usize>id) << 2), nnz);
}

// Extract reciprocal diagonal for fast Gauss-Seidel / Jacobi smoothing
export function csrExtractDiag(id: i32): void {
  const n = csrRows(id);
  const rp = csrRowPtr(id);
  const ci = csrColIdx(id);
  const vl = csrVal(id);
  const di = csrDiagInv(id);

  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    let diag: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      if (load<i32>(ci + ((<usize>p) << 2)) == i) {
        diag = load<f64>(vl + ((<usize>p) << 3));
        break;
      }
    }
    const inv: f64 = Math.abs(diag) > 1.0e-30 ? 1.0 / diag : 0.0;
    store<f64>(di + ((<usize>i) << 3), inv);
  }
}

// y = A * x
export function csrSpMV(id: i32, xPtr: usize, yPtr: usize): void {
  const n = csrRows(id);
  const rp = csrRowPtr(id);
  const ci = csrColIdx(id);
  const vl = csrVal(id);

  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    let sum: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      const col = load<i32>(ci + ((<usize>p) << 2));
      sum += load<f64>(vl + ((<usize>p) << 3)) * load<f64>(xPtr + ((<usize>col) << 3));
    }
    store<f64>(yPtr + ((<usize>i) << 3), sum);
  }
}

// y += A * x (prolongation correction)
export function csrSpMVAdd(id: i32, xPtr: usize, yPtr: usize): void {
  const n = csrRows(id);
  const rp = csrRowPtr(id);
  const ci = csrColIdx(id);
  const vl = csrVal(id);

  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    let sum: f64 = load<f64>(yPtr + ((<usize>i) << 3));
    for (let p: i32 = start; p < end; p++) {
      const col = load<i32>(ci + ((<usize>p) << 2));
      sum += load<f64>(vl + ((<usize>p) << 3)) * load<f64>(xPtr + ((<usize>col) << 3));
    }
    store<f64>(yPtr + ((<usize>i) << 3), sum);
  }
}

// r = b - A * x
export function csrResidual(id: i32, bPtr: usize, xPtr: usize, rPtr: usize): void {
  const n = csrRows(id);
  const rp = csrRowPtr(id);
  const ci = csrColIdx(id);
  const vl = csrVal(id);

  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    let sum: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      const col = load<i32>(ci + ((<usize>p) << 2));
      sum += load<f64>(vl + ((<usize>p) << 3)) * load<f64>(xPtr + ((<usize>col) << 3));
    }
    store<f64>(rPtr + ((<usize>i) << 3), load<f64>(bPtr + ((<usize>i) << 3)) - sum);
  }
}

// Exact O(nrows + ncols + nnz) CSR transpose via counting sort (preserves sorted columns!)
export function csrTranspose(id: i32): i32 {
  const nrows = csrRows(id);
  const ncols = csrCols(id);
  const nnz = csrNnz(id);
  const aRp = csrRowPtr(id);
  const aCi = csrColIdx(id);
  const aVl = csrVal(id);

  const tId = csrAlloc(ncols, nrows, nnz);
  const tRp = csrRowPtr(tId);
  const tCi = csrColIdx(tId);
  const tVl = csrVal(tId);

  zeroI32(tRp, ncols + 1);
  for (let p: i32 = 0; p < nnz; p++) {
    const col = load<i32>(aCi + ((<usize>p) << 2));
    const slot = tRp + ((<usize>(col + 1)) << 2);
    store<i32>(slot, load<i32>(slot) + 1);
  }
  for (let c: i32 = 0; c < ncols; c++) {
    const cur = load<i32>(tRp + ((<usize>c) << 2));
    const nxt = load<i32>(tRp + ((<usize>(c + 1)) << 2));
    store<i32>(tRp + ((<usize>(c + 1)) << 2), cur + nxt);
  }

  const mark = arenaMark();
  const nextPos = arenaAllocI32(ncols);
  for (let c: i32 = 0; c < ncols; c++) {
    store<i32>(nextPos + ((<usize>c) << 2), load<i32>(tRp + ((<usize>c) << 2)));
  }

  for (let r: i32 = 0; r < nrows; r++) {
    const start = load<i32>(aRp + ((<usize>r) << 2));
    const end = load<i32>(aRp + ((<usize>(r + 1)) << 2));
    for (let p: i32 = start; p < end; p++) {
      const col = load<i32>(aCi + ((<usize>p) << 2));
      const posSlot = nextPos + ((<usize>col) << 2);
      const dst = load<i32>(posSlot);
      store<i32>(posSlot, dst + 1);
      store<i32>(tCi + ((<usize>dst) << 2), r);
      store<f64>(tVl + ((<usize>dst) << 3), load<f64>(aVl + ((<usize>p) << 3)));
    }
  }

  arenaRewind(mark);
  return tId;
}

// Insertion sort small row column list in ascending order
@inline
function sortRowCols(colsPtr: usize, count: i32): void {
  for (let i: i32 = 1; i < count; i++) {
    const key = load<i32>(colsPtr + ((<usize>i) << 2));
    let j = i - 1;
    while (j >= 0 && load<i32>(colsPtr + ((<usize>j) << 2)) > key) {
      store<i32>(colsPtr + ((<usize>(j + 1)) << 2), load<i32>(colsPtr + ((<usize>j) << 2)));
      j--;
    }
    store<i32>(colsPtr + ((<usize>(j + 1)) << 2), key);
  }
}

// Two-phase Gustavson Sparse Matrix-Matrix Multiplication: C = A * B
// Produces strictly column-sorted CSR with optional drop-tolerance pruning (preserving diagonal).
export function csrSpGEMM(aId: i32, bId: i32, dropTol: f64): i32 {
  const m = csrRows(aId);
  const n = csrCols(bId);
  const aRp = csrRowPtr(aId);
  const aCi = csrColIdx(aId);
  const aVl = csrVal(aId);
  const bRp = csrRowPtr(bId);
  const bCi = csrColIdx(bId);
  const bVl = csrVal(bId);

  // Phase 1: Symbolic row-wise upper-bound nnz count
  const symMark = arenaMark();
  const marker = arenaAllocI32(n);
  const rowCounts = arenaAllocI32(m);
  fillI32(marker, n, -1);

  let totalNnz: i32 = 0;
  for (let i: i32 = 0; i < m; i++) {
    const aStart = load<i32>(aRp + ((<usize>i) << 2));
    const aEnd = load<i32>(aRp + ((<usize>(i + 1)) << 2));
    let count: i32 = 0;
    for (let ap: i32 = aStart; ap < aEnd; ap++) {
      const k = load<i32>(aCi + ((<usize>ap) << 2));
      const bStart = load<i32>(bRp + ((<usize>k) << 2));
      const bEnd = load<i32>(bRp + ((<usize>(k + 1)) << 2));
      for (let bp: i32 = bStart; bp < bEnd; bp++) {
        const j = load<i32>(bCi + ((<usize>bp) << 2));
        const mSlot = marker + ((<usize>j) << 2);
        if (load<i32>(mSlot) != i) {
          store<i32>(mSlot, i);
          count++;
        }
      }
    }
    store<i32>(rowCounts + ((<usize>i) << 2), count);
    totalNnz += count;
  }

  // Rewind symbolic scratch before allocating persistent C matrix so C stays compact in arena!
  arenaRewind(symMark);

  const cId = csrAlloc(m, n, totalNnz);
  const cRp = csrRowPtr(cId);
  const cCi = csrColIdx(cId);
  const cVl = csrVal(cId);

  // Phase 2: Numeric accumulation with sparse active-column tracking
  const numMark = arenaMark();
  const numMarker = arenaAllocI32(n);
  const acc = arenaAllocF64(n);
  const activeCols = arenaAllocI32(n);
  fillI32(numMarker, n, -1);
  zeroF64(acc, n);

  let writePos: i32 = 0;
  store<i32>(cRp, 0);

  for (let i: i32 = 0; i < m; i++) {
    const aStart = load<i32>(aRp + ((<usize>i) << 2));
    const aEnd = load<i32>(aRp + ((<usize>(i + 1)) << 2));
    let activeCnt: i32 = 0;

    for (let ap: i32 = aStart; ap < aEnd; ap++) {
      const k = load<i32>(aCi + ((<usize>ap) << 2));
      const aVal = load<f64>(aVl + ((<usize>ap) << 3));
      if (aVal == 0.0) continue;

      const bStart = load<i32>(bRp + ((<usize>k) << 2));
      const bEnd = load<i32>(bRp + ((<usize>(k + 1)) << 2));
      for (let bp: i32 = bStart; bp < bEnd; bp++) {
        const j = load<i32>(bCi + ((<usize>bp) << 2));
        const prod = aVal * load<f64>(bVl + ((<usize>bp) << 3));
        const mSlot = numMarker + ((<usize>j) << 2);
        const aSlot = acc + ((<usize>j) << 3);
        if (load<i32>(mSlot) != i) {
          store<i32>(mSlot, i);
          store<f64>(aSlot, prod);
          store<i32>(activeCols + ((<usize>activeCnt) << 2), j);
          activeCnt++;
        } else {
          store<f64>(aSlot, load<f64>(aSlot) + prod);
        }
      }
    }

    sortRowCols(activeCols, activeCnt);

    for (let t: i32 = 0; t < activeCnt; t++) {
      const j = load<i32>(activeCols + ((<usize>t) << 2));
      const aSlot = acc + ((<usize>j) << 3);
      const val = load<f64>(aSlot);
      store<f64>(aSlot, 0.0);
      if (j == i || Math.abs(val) > dropTol) {
        store<i32>(cCi + ((<usize>writePos) << 2), j);
        store<f64>(cVl + ((<usize>writePos) << 3), val);
        writePos++;
      }
    }
    store<i32>(cRp + ((<usize>(i + 1)) << 2), writePos);
  }

  csrSetNnz(cId, writePos);
  arenaRewind(numMark);
  return cId;
}

// Vector linear algebra primitives
export function vecDot(aPtr: usize, bPtr: usize, n: i32): f64 {
  let s: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const off = (<usize>i) << 3;
    s += load<f64>(aPtr + off) * load<f64>(bPtr + off);
  }
  return s;
}

export function vecNorm2(aPtr: usize, n: i32): f64 {
  return Math.sqrt(vecDot(aPtr, aPtr, n));
}

export function vecSubNorm2(aPtr: usize, bPtr: usize, n: i32): f64 {
  let s: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const off = (<usize>i) << 3;
    const d = load<f64>(aPtr + off) - load<f64>(bPtr + off);
    s += d * d;
  }
  return Math.sqrt(s);
}

// y += alpha * x
export function vecAxpy(yPtr: usize, xPtr: usize, alpha: f64, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    const off = (<usize>i) << 3;
    store<f64>(yPtr + off, load<f64>(yPtr + off) + alpha * load<f64>(xPtr + off));
  }
}

// p = z + beta * p
export function vecXpby(pPtr: usize, zPtr: usize, beta: f64, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    const off = (<usize>i) << 3;
    store<f64>(pPtr + off, load<f64>(zPtr + off) + beta * load<f64>(pPtr + off));
  }
}
