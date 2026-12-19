// Sparse CSR Engine, Classical Ruge-Stueben Algebraic Multigrid (AMG),
// and Right-Preconditioned Restarted GMRES(m) Solver.

import {
  arenaAllocF64, arenaAllocI32, arenaAllocI8, arenaRestore, arenaSave,
  getF64, getI32, getI8, setF64, setI32, setI8,
  vecAxpy, vecCopy, vecDot, vecNorm2, vecZero,
} from "./arena";
import { luFactor, luSolve } from "./dense";

// Compact CSR descriptor table (zero GC objects; stored in static memory)
// Each slot has 6 u32 words: nrows, ncols, nnz, rowPtr, colIdx, vals
const MAX_CSR: i32 = 24;
const CSR_TABLE: usize = memory.data(MAX_CSR * 24);
let csrCount: i32 = 0;

export function csrResetTable(): void {
  csrCount = 0;
}

function csrAllocSlot(nrows: i32, ncols: i32, nnz: i32, rowPtr: usize, colIdx: usize, vals: usize): i32 {
  const id = csrCount++;
  const base = CSR_TABLE + (<usize>id) * 24;
  store<i32>(base + 0, nrows);
  store<i32>(base + 4, ncols);
  store<i32>(base + 8, nnz);
  store<u32>(base + 12, <u32>rowPtr);
  store<u32>(base + 16, <u32>colIdx);
  store<u32>(base + 20, <u32>vals);
  return id;
}

@inline export function csrRows(id: i32): i32 { return load<i32>(CSR_TABLE + (<usize>id) * 24 + 0); }
@inline export function csrCols(id: i32): i32 { return load<i32>(CSR_TABLE + (<usize>id) * 24 + 4); }
@inline export function csrNnz(id: i32): i32 { return load<i32>(CSR_TABLE + (<usize>id) * 24 + 8); }
@inline export function csrRowPtr(id: i32): usize { return <usize>load<u32>(CSR_TABLE + (<usize>id) * 24 + 12); }
@inline export function csrColIdx(id: i32): usize { return <usize>load<u32>(CSR_TABLE + (<usize>id) * 24 + 16); }
@inline export function csrVals(id: i32): usize { return <usize>load<u32>(CSR_TABLE + (<usize>id) * 24 + 20); }

// Sparse matrix-vector product y = A * x
export function csrSpMV(aId: i32, x: usize, y: usize): void {
  const nrows = csrRows(aId);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const av = csrVals(aId);

  for (let i: i32 = 0; i < nrows; i++) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    let sum: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      sum += getF64(av, p) * getF64(x, getI32(ci, p));
    }
    setF64(y, i, sum);
  }
}

// Sparse matrix transpose: B = A^T
export function csrTranspose(aId: i32): i32 {
  const m = csrRows(aId);
  const n = csrCols(aId);
  const nnz = csrNnz(aId);
  const aRp = csrRowPtr(aId);
  const aCi = csrColIdx(aId);
  const aVal = csrVals(aId);

  const bRp = arenaAllocI32(n + 1);
  const bCi = arenaAllocI32(nnz);
  const bVal = arenaAllocF64(nnz);

  for (let p: i32 = 0; p < nnz; p++) {
    const col = getI32(aCi, p);
    setI32(bRp, col + 1, getI32(bRp, col + 1) + 1);
  }
  for (let j: i32 = 0; j < n; j++) {
    setI32(bRp, j + 1, getI32(bRp, j + 1) + getI32(bRp, j));
  }

  const mark = arenaSave();
  const nextPos = arenaAllocI32(n);
  memory.copy(nextPos, bRp, (<usize>n) << 2);

  for (let i: i32 = 0; i < m; i++) {
    const start = getI32(aRp, i);
    const end = getI32(aRp, i + 1);
    for (let p: i32 = start; p < end; p++) {
      const j = getI32(aCi, p);
      const dst = getI32(nextPos, j);
      setI32(nextPos, j, dst + 1);
      setI32(bCi, dst, i);
      setF64(bVal, dst, getF64(aVal, p));
    }
  }

  arenaRestore(mark);
  return csrAllocSlot(n, m, nnz, bRp, bCi, bVal);
}

// Sparse matrix-matrix product C = A * B (Gustavson's row-by-row algorithm)
export function csrSpGemm(aId: i32, bId: i32): i32 {
  const m = csrRows(aId);
  const n = csrCols(bId);
  const aRp = csrRowPtr(aId);
  const aCi = csrColIdx(aId);
  const aVal = csrVals(aId);
  const bRp = csrRowPtr(bId);
  const bCi = csrColIdx(bId);
  const bVal = csrVals(bId);

  const cRp = arenaAllocI32(m + 1);
  // First pass: symbolic count of nonzeros per row
  const markSym = arenaSave();
  const marker = arenaAllocI32(n);
  for (let j: i32 = 0; j < n; j++) setI32(marker, j, -1);

  let totalNnz: i32 = 0;
  for (let i: i32 = 0; i < m; i++) {
    setI32(cRp, i, totalNnz);
    const aStart = getI32(aRp, i);
    const aEnd = getI32(aRp, i + 1);
    for (let pa: i32 = aStart; pa < aEnd; pa++) {
      const k = getI32(aCi, pa);
      const bStart = getI32(bRp, k);
      const bEnd = getI32(bRp, k + 1);
      for (let pb: i32 = bStart; pb < bEnd; pb++) {
        const j = getI32(bCi, pb);
        if (getI32(marker, j) != i) {
          setI32(marker, j, i);
          totalNnz++;
        }
      }
    }
  }
  setI32(cRp, m, totalNnz);
  arenaRestore(markSym);

  const cCi = arenaAllocI32(totalNnz);
  const cVal = arenaAllocF64(totalNnz);

  // Second pass: numeric accumulation
  const markNum = arenaSave();
  const colMark = arenaAllocI32(n);
  const accum = arenaAllocF64(n);
  const rowCols = arenaAllocI32(n);
  for (let j: i32 = 0; j < n; j++) setI32(colMark, j, -1);

  let writePos: i32 = 0;
  for (let i: i32 = 0; i < m; i++) {
    let rowCount: i32 = 0;
    const aStart = getI32(aRp, i);
    const aEnd = getI32(aRp, i + 1);
    for (let pa: i32 = aStart; pa < aEnd; pa++) {
      const k = getI32(aCi, pa);
      const aik = getF64(aVal, pa);
      const bStart = getI32(bRp, k);
      const bEnd = getI32(bRp, k + 1);
      for (let pb: i32 = bStart; pb < bEnd; pb++) {
        const j = getI32(bCi, pb);
        const prod = aik * getF64(bVal, pb);
        if (getI32(colMark, j) != i) {
          setI32(colMark, j, i);
          setF64(accum, j, prod);
          setI32(rowCols, rowCount++, j);
        } else {
          setF64(accum, j, getF64(accum, j) + prod);
        }
      }
    }

    // Insertion-sort row columns for deterministic canonical CSR order
    for (let r: i32 = 1; r < rowCount; r++) {
      const key = getI32(rowCols, r);
      let s = r - 1;
      while (s >= 0 && getI32(rowCols, s) > key) {
        setI32(rowCols, s + 1, getI32(rowCols, s));
        s--;
      }
      setI32(rowCols, s + 1, key);
    }

    for (let r: i32 = 0; r < rowCount; r++) {
      const j = getI32(rowCols, r);
      setI32(cCi, writePos, j);
      setF64(cVal, writePos, getF64(accum, j));
      writePos++;
    }
  }

  arenaRestore(markNum);
  return csrAllocSlot(m, n, totalNnz, cRp, cCi, cVal);
}

// Build 2D anisotropic variable-coefficient elliptic PDE matrix (nx x ny) in CSR format
export function buildAnisotropicPdeCsr(nx: i32, ny: i32, anisoRatio: f64, shift: f64): i32 {
  const n = nx * ny;
  const maxNnz = n * 7;
  const rp = arenaAllocI32(n + 1);
  const ci = arenaAllocI32(maxNnz);
  const av = arenaAllocF64(maxNnz);

  let pos: i32 = 0;
  for (let iy: i32 = 0; iy < ny; iy++) {
    for (let ix: i32 = 0; ix < nx; ix++) {
      const row = iy * nx + ix;
      setI32(rp, row, pos);

      // Spatially varying diffusivity field
      const kx = 1.0 + 0.35 * (<f64>((ix * 7 + iy * 3) % 11)) / 10.0;
      const ky = anisoRatio * (1.0 + 0.25 * (<f64>((ix * 5 + iy * 11) % 13)) / 12.0);
      const kd = 0.08 * Math.min(kx, ky); // mild diagonal coupling

      let diag = shift;
      // South-West
      if (iy > 0 && ix > 0) {
        setI32(ci, pos, (iy - 1) * nx + (ix - 1));
        setF64(av, pos, -kd);
        diag += kd;
        pos++;
      }
      // South
      if (iy > 0) {
        setI32(ci, pos, (iy - 1) * nx + ix);
        setF64(av, pos, -ky);
        diag += ky;
        pos++;
      } else {
        diag += ky; // Dirichlet boundary contribution
      }
      // West
      if (ix > 0) {
        setI32(ci, pos, iy * nx + (ix - 1));
        setF64(av, pos, -kx);
        diag += kx;
        pos++;
      } else {
        diag += kx;
      }
      // Diagonal placeholder
      const diagPos = pos++;
      setI32(ci, diagPos, row);
      // East
      if (ix + 1 < nx) {
        setI32(ci, pos, iy * nx + (ix + 1));
        setF64(av, pos, -kx);
        diag += kx;
        pos++;
      } else {
        diag += kx;
      }
      // North
      if (iy + 1 < ny) {
        setI32(ci, pos, (iy + 1) * nx + ix);
        setF64(av, pos, -ky);
        diag += ky;
        pos++;
      } else {
        diag += ky;
      }
      // North-East
      if (iy + 1 < ny && ix + 1 < nx) {
        setI32(ci, pos, (iy + 1) * nx + (ix + 1));
        setF64(av, pos, -kd);
        diag += kd;
        pos++;
      }
      setF64(av, diagPos, diag);
    }
  }
  setI32(rp, n, pos);
  return csrAllocSlot(n, n, pos, rp, ci, av);
}

// --- Classical Ruge-Stueben AMG Hierarchy (up to 3 levels) ---
const MAX_LEVELS: i32 = 3;
const amgA: usize = memory.data(4 * 4);
const amgP: usize = memory.data(4 * 4);
const amgR: usize = memory.data(4 * 4);
let amgNumLevels: i32 = 0;
let amgCoarseLu: usize = 0;
let amgCoarsePiv: usize = 0;
let amgCoarseN: i32 = 0;

// Build Ruge-Stueben C/F splitting & direct interpolation P for matrix aId
function buildRugeStuebenProlongation(aId: i32, theta: f64): i32 {
  const n = csrRows(aId);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const av = csrVals(aId);

  const mark = arenaSave();
  // 1. Strength-of-connection flags per nonzero entry (i8: 1 = strong, 0 = weak)
  const nnz = csrNnz(aId);
  const isStrong = arenaAllocI8(nnz);
  const lambda = arenaAllocI32(n); // transpose strength count |S_i^T|
  const cfState = arenaAllocI8(n); // 0 = undecided, 1 = C-point, -1 = F-point (signed i8!)

  for (let i: i32 = 0; i < n; i++) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    let maxNeg: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      const j = getI32(ci, p);
      if (j == i) continue;
      const neg = -getF64(av, p);
      if (neg > maxNeg) maxNeg = neg;
    }
    const thresh = theta * maxNeg;
    if (thresh > 0.0) {
      for (let p: i32 = start; p < end; p++) {
        const j = getI32(ci, p);
        if (j != i && -getF64(av, p) >= thresh) {
          setI8(isStrong, p, 1);
          setI32(lambda, j, getI32(lambda, j) + 1);
        }
      }
    }
  }

  // Build transpose strength adjacency S^T for fast neighbor updates during C/F coarsening
  const stRp = arenaAllocI32(n + 1);
  for (let i: i32 = 0; i < n; i++) {
    setI32(stRp, i + 1, getI32(stRp, i) + getI32(lambda, i));
  }
  const stTotal = getI32(stRp, n);
  const stCi = arenaAllocI32(stTotal > 0 ? stTotal : 1);
  const stPos = arenaAllocI32(n);
  memory.copy(stPos, stRp, (<usize>n) << 2);
  for (let i: i32 = 0; i < n; i++) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    for (let p: i32 = start; p < end; p++) {
      if (getI8(isStrong, p) != 0) {
        const j = getI32(ci, p);
        const dst = getI32(stPos, j);
        setI32(stPos, j, dst + 1);
        setI32(stCi, dst, i);
      }
    }
  }

  // 2. Greedy Ruge-Stueben C/F splitting
  let undecided = n;
  let numCoarse: i32 = 0;
  while (undecided > 0) {
    let best: i32 = -1;
    let bestLam: i32 = -1;
    for (let i: i32 = 0; i < n; i++) {
      if (getI8(cfState, i) == 0) {
        const l = getI32(lambda, i);
        if (l > bestLam) {
          bestLam = l;
          best = i;
        }
      }
    }
    if (best < 0) break;

    // Mark best as C-point
    setI8(cfState, best, 1);
    numCoarse++;
    undecided--;

    // Every undecided point strongly influenced by `best` becomes an F-point
    const sStart = getI32(stRp, best);
    const sEnd = getI32(stRp, best + 1);
    for (let ps: i32 = sStart; ps < sEnd; ps++) {
      const fNode = getI32(stCi, ps);
      if (getI8(cfState, fNode) == 0) {
        setI8(cfState, fNode, -1);
        undecided--;
        // Increment lambda of undecided strong neighbors of fNode
        const fStart = getI32(rp, fNode);
        const fEnd = getI32(rp, fNode + 1);
        for (let pf: i32 = fStart; pf < fEnd; pf++) {
          if (getI8(isStrong, pf) != 0) {
            const nbr = getI32(ci, pf);
            if (getI8(cfState, nbr) == 0) {
              setI32(lambda, nbr, getI32(lambda, nbr) + 1);
            }
          }
        }
      }
    }
  }

  // Map coarse indices
  const coarseMap = arenaAllocI32(n);
  let cIdx: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (getI8(cfState, i) == 1) {
      setI32(coarseMap, i, cIdx++);
    } else {
      setI32(coarseMap, i, -1);
    }
  }

  // Count nonzeros in P
  let pNnz: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (getI8(cfState, i) == 1) {
      pNnz++;
    } else {
      const start = getI32(rp, i);
      const end = getI32(rp, i + 1);
      for (let p: i32 = start; p < end; p++) {
        const j = getI32(ci, p);
        if (getI8(isStrong, p) != 0 && getI8(cfState, j) == 1) {
          pNnz++;
        }
      }
    }
  }

  // Keep temporary arrays alive until P is populated, then copy P out cleanly?
  // Better: allocate P buffers AFTER saving the compact arrays we need, or allocate P right after mark!
  // Let's copy needed compact arrays (cfState, isStrong, coarseMap) into small persistent area? No: just copy P arrays after building in scratch!
  const pRpTmp = arenaAllocI32(n + 1);
  const pCiTmp = arenaAllocI32(pNnz > 0 ? pNnz : 1);
  const pValTmp = arenaAllocF64(pNnz > 0 ? pNnz : 1);

  let writePos: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    setI32(pRpTmp, i, writePos);
    if (getI8(cfState, i) == 1) {
      setI32(pCiTmp, writePos, getI32(coarseMap, i));
      setF64(pValTmp, writePos, 1.0);
      writePos++;
      continue;
    }

    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    let aii: f64 = 0.0;
    let sumAllNeg: f64 = 0.0;
    let sumStrongCNeg: f64 = 0.0;
    let weakSum: f64 = 0.0;

    for (let p: i32 = start; p < end; p++) {
      const j = getI32(ci, p);
      const v = getF64(av, p);
      if (j == i) {
        aii = v;
      } else if (getI8(isStrong, p) != 0 && getI8(cfState, j) == 1) {
        sumStrongCNeg += v;
        sumAllNeg += v;
      } else if (getI8(isStrong, p) != 0) {
        // Strong F-neighbor: rescale direct interpolation weight (Ruge-Stueben direct scaling)
        sumAllNeg += v;
      } else {
        // Weak neighbor: lump onto diagonal
        weakSum += v;
      }
    }

    const denom = aii + weakSum;
    const alpha = Math.abs(sumStrongCNeg) > 1e-15 ? sumAllNeg / sumStrongCNeg : 1.0;
    const scale = Math.abs(denom) > 1e-15 ? -alpha / denom : 0.0;

    for (let p: i32 = start; p < end; p++) {
      const j = getI32(ci, p);
      if (getI8(isStrong, p) != 0 && getI8(cfState, j) == 1) {
        setI32(pCiTmp, writePos, getI32(coarseMap, j));
        setF64(pValTmp, writePos, scale * getF64(av, p));
        writePos++;
      }
    }
  }
  setI32(pRpTmp, n, writePos);

  // Copy finalized P into permanent arena region by restoring scratch mark carefully:
  // Since pRpTmp/pCiTmp/pValTmp live inside [mark..current], copy them forward only if needed;
  // here our 3 MiB arena easily fits all 3 AMG levels (~150 KiB total), so keep P in place!
  return csrAllocSlot(n, numCoarse, writePos, pRpTmp, pCiTmp, pValTmp);
}

// Setup 3-level Ruge-Stueben AMG hierarchy
export function amgSetup(aFineId: i32): i32 {
  setI32(amgA, 0, aFineId);
  amgNumLevels = 1;

  for (let lvl: i32 = 0; lvl < MAX_LEVELS - 1; lvl++) {
    const aCur = getI32(amgA, lvl);
    const nCur = csrRows(aCur);
    if (nCur <= 36) break;

    const pId = buildRugeStuebenProlongation(aCur, 0.25);
    const nCoarse = csrCols(pId);
    if (nCoarse <= 2 || nCoarse >= nCur - 2) break;

    const rId = csrTranspose(pId);
    const apId = csrSpGemm(aCur, pId);
    const acId = csrSpGemm(rId, apId);

    setI32(amgP, lvl, pId);
    setI32(amgR, lvl, rId);
    setI32(amgA, lvl + 1, acId);
    amgNumLevels = lvl + 2;
  }

  // Factor coarsest grid matrix densely via LU for exact coarse-grid solve
  const coarsestA = getI32(amgA, amgNumLevels - 1);
  amgCoarseN = csrRows(coarsestA);
  amgCoarseLu = arenaAllocF64(amgCoarseN * amgCoarseN);
  amgCoarsePiv = arenaAllocI32(amgCoarseN);
  const rp = csrRowPtr(coarsestA);
  const ci = csrColIdx(coarsestA);
  const av = csrVals(coarsestA);
  for (let i: i32 = 0; i < amgCoarseN; i++) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    for (let p: i32 = start; p < end; p++) {
      setF64(amgCoarseLu, i * amgCoarseN + getI32(ci, p), getF64(av, p));
    }
  }
  luFactor(amgCoarseLu, amgCoarsePiv, amgCoarseN);
  return amgNumLevels;
}

// Symmetric Gauss-Seidel smoother (forward + backward sweep)
function smoothSymmetricGS(aId: i32, x: usize, b: usize): void {
  const n = csrRows(aId);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const av = csrVals(aId);

  // Forward sweep
  for (let i: i32 = 0; i < n; i++) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    let sum = getF64(b, i);
    let diag: f64 = 1.0;
    for (let p: i32 = start; p < end; p++) {
      const j = getI32(ci, p);
      const v = getF64(av, p);
      if (j == i) diag = v;
      else sum -= v * getF64(x, j);
    }
    setF64(x, i, sum / diag);
  }
  // Backward sweep
  for (let i: i32 = n - 1; i >= 0; i--) {
    const start = getI32(rp, i);
    const end = getI32(rp, i + 1);
    let sum = getF64(b, i);
    let diag: f64 = 1.0;
    for (let p: i32 = start; p < end; p++) {
      const j = getI32(ci, p);
      const v = getF64(av, p);
      if (j == i) diag = v;
      else sum -= v * getF64(x, j);
    }
    setF64(x, i, sum / diag);
  }
}

// Recursive AMG V-cycle preconditioner: solves A_lvl * x ~= b
function amgVCycle(lvl: i32, x: usize, b: usize): void {
  const aId = getI32(amgA, lvl);
  const n = csrRows(aId);

  if (lvl == amgNumLevels - 1) {
    luSolve(amgCoarseLu, amgCoarsePiv, b, x, amgCoarseN);
    return;
  }

  // Pre-smooth
  smoothSymmetricGS(aId, x, b);

  // Compute residual r = b - A * x
  const mark = arenaSave();
  const r = arenaAllocF64(n);
  csrSpMV(aId, x, r);
  for (let i: i32 = 0; i < n; i++) {
    setF64(r, i, getF64(b, i) - getF64(r, i));
  }

  // Restrict residual: r_c = R * r
  const rId = getI32(amgR, lvl);
  const pId = getI32(amgP, lvl);
  const nc = csrRows(rId);
  const rc = arenaAllocF64(nc);
  const ec = arenaAllocF64(nc);
  csrSpMV(rId, r, rc);

  // Solve coarse grid recursively
  amgVCycle(lvl + 1, ec, rc);

  // Prolongate correction: x += P * e_c
  const ef = arenaAllocF64(n);
  csrSpMV(pId, ec, ef);
  vecAxpy(x, ef, 1.0, n);

  arenaRestore(mark);

  // Post-smooth
  smoothSymmetricGS(aId, x, b);
}

// Right-Preconditioned Restarted GMRES(m) with AMG V-cycle preconditioner
// Returns total Arnoldi iterations executed.
export function gmresAmgSolve(aId: i32, b: usize, x: usize, m: i32, maxRestarts: i32, tol: f64): i32 {
  const n = csrRows(aId);
  const mark = arenaSave();

  const r = arenaAllocF64(n);
  const w = arenaAllocF64(n);
  const vBasis = arenaAllocF64((m + 1) * n); // Arnoldi basis vectors V[0..m]
  const zBasis = arenaAllocF64(m * n);       // Preconditioned vectors Z[0..m-1] = M^{-1} V[j]
  const hMat = arenaAllocF64((m + 1) * m);   // Upper Hessenberg H
  const cs = arenaAllocF64(m);
  const sn = arenaAllocF64(m);
  const gVec = arenaAllocF64(m + 1);
  const ySol = arenaAllocF64(m);

  const bNorm = vecNorm2(b, n);
  const target = tol * (bNorm > 1e-12 ? bNorm : 1.0);
  let totalIters: i32 = 0;

  for (let restart: i32 = 0; restart < maxRestarts; restart++) {
    // r = b - A * x
    csrSpMV(aId, x, r);
    for (let i: i32 = 0; i < n; i++) setF64(r, i, getF64(b, i) - getF64(r, i));
    const beta = vecNorm2(r, n);
    if (beta <= target) break;

    // V[0] = r / beta
    const v0 = vBasis;
    const invBeta = 1.0 / beta;
    for (let i: i32 = 0; i < n; i++) setF64(v0, i, getF64(r, i) * invBeta);
    vecZero(gVec, m + 1);
    setF64(gVec, 0, beta);
    vecZero(hMat, (m + 1) * m);

    let kDone: i32 = 0;
    for (let j: i32 = 0; j < m; j++) {
      totalIters++;
      const vj = vBasis + ((<usize>(j * n)) << 3);
      const zj = zBasis + ((<usize>(j * n)) << 3);
      vecZero(zj, n);
      amgVCycle(0, zj, vj);
      csrSpMV(aId, zj, w);

      // Modified Gram-Schmidt orthogonalization
      for (let i: i32 = 0; i <= j; i++) {
        const vi = vBasis + ((<usize>(i * n)) << 3);
        const hij = vecDot(w, vi, n);
        setF64(hMat, i * m + j, hij);
        vecAxpy(w, vi, -hij, n);
      }
      const hNext = vecNorm2(w, n);
      setF64(hMat, (j + 1) * m + j, hNext);

      if (hNext > 1e-14) {
        const vj1 = vBasis + ((<usize>((j + 1) * n)) << 3);
        const invH = 1.0 / hNext;
        for (let i: i32 = 0; i < n; i++) setF64(vj1, i, getF64(w, i) * invH);
      }

      // Apply previous Givens rotations to column j of H
      for (let i: i32 = 0; i < j; i++) {
        const c = getF64(cs, i);
        const s = getF64(sn, i);
        const h1 = getF64(hMat, i * m + j);
        const h2 = getF64(hMat, (i + 1) * m + j);
        setF64(hMat, i * m + j, c * h1 + s * h2);
        setF64(hMat, (i + 1) * m + j, -s * h1 + c * h2);
      }

      // Compute new Givens rotation to eliminate H[j+1, j]
      const hjj = getF64(hMat, j * m + j);
      const hj1j = getF64(hMat, (j + 1) * m + j);
      const denom = Math.sqrt(hjj * hjj + hj1j * hj1j);
      const c = denom > 1e-15 ? hjj / denom : 1.0;
      const s = denom > 1e-15 ? hj1j / denom : 0.0;
      setF64(cs, j, c);
      setF64(sn, j, s);
      setF64(hMat, j * m + j, c * hjj + s * hj1j);
      setF64(hMat, (j + 1) * m + j, 0.0);

      const gj = getF64(gVec, j);
      setF64(gVec, j, c * gj);
      setF64(gVec, j + 1, -s * gj);

      kDone = j + 1;
      if (Math.abs(getF64(gVec, j + 1)) <= target) break;
    }

    // Back-substitution for y in H[0..kDone, 0..kDone] * y = g[0..kDone]
    for (let i: i32 = kDone - 1; i >= 0; i--) {
      let sum = getF64(gVec, i);
      for (let j: i32 = i + 1; j < kDone; j++) {
        sum -= getF64(hMat, i * m + j) * getF64(ySol, j);
      }
      const diag = getF64(hMat, i * m + i);
      setF64(ySol, i, Math.abs(diag) > 1e-15 ? sum / diag : 0.0);
    }

    // Update solution x += sum_{j=0..kDone-1} y[j] * Z[j]
    for (let j: i32 = 0; j < kDone; j++) {
      const zj = zBasis + ((<usize>(j * n)) << 3);
      vecAxpy(x, zj, getF64(ySol, j), n);
    }

    if (Math.abs(getF64(gVec, kDone)) <= target) break;
  }

  arenaRestore(mark);
  return totalIters;
}

export function getAmgLevelRows(lvl: i32): i32 {
  return lvl < amgNumLevels ? csrRows(getI32(amgA, lvl)) : 0;
}
export function getAmgLevelNnz(lvl: i32): i32 {
  return lvl < amgNumLevels ? csrNnz(getI32(amgA, lvl)) : 0;
}
