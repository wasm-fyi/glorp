// Multilevel Ruge-Stueben AMG Hierarchy Setup, V/W-Cycle, and AMG-PCG Solver

import { arenaAllocF64, copyF64, zeroF64 } from "./arena";
import { rugeStuebenCoarsen } from "./coarsen";
import {
  csrNnz,
  csrResidual,
  csrRows,
  csrSpMV,
  csrSpMVAdd,
  vecAxpy,
  vecDot,
  vecNorm2,
  vecXpby
} from "./csr";
import { buildTransferAndCoarseOp, lastPId, lastRId } from "./interp";
import {
  smoothGaussSeidelBackward,
  smoothGaussSeidelForward,
  solveCoarseDenseLU
} from "./smoother";

export const MAX_LEVELS: i32 = 12;

// Static hierarchy tables (zero GC objects)
const lvlA = memory.data(MAX_LEVELS * 4);
const lvlP = memory.data(MAX_LEVELS * 4);
const lvlR = memory.data(MAX_LEVELS * 4);
const lvlX = memory.data(MAX_LEVELS * 4);
const lvlB = memory.data(MAX_LEVELS * 4);
const lvlRes = memory.data(MAX_LEVELS * 4);

export let numLevels: i32 = 0;
export let totalGridPts: i32 = 0;
export let totalOpNnz: i32 = 0;
export let lastRelRes: f64 = 1.0;

@inline
export function levelA(l: i32): i32 {
  return load<i32>(lvlA + ((<usize>l) << 2));
}

@inline
function levelP(l: i32): i32 {
  return load<i32>(lvlP + ((<usize>l) << 2));
}

@inline
function levelR(l: i32): i32 {
  return load<i32>(lvlR + ((<usize>l) << 2));
}

@inline
function levelX(l: i32): usize {
  return <usize>load<u32>(lvlX + ((<usize>l) << 2));
}

@inline
function levelB(l: i32): usize {
  return <usize>load<u32>(lvlB + ((<usize>l) << 2));
}

@inline
function levelRes(l: i32): usize {
  return <usize>load<u32>(lvlRes + ((<usize>l) << 2));
}

// Build complete multilevel Ruge-Stueben AMG hierarchy from fine operator A_0
export function amgSetup(a0Id: i32, theta: f64, minCoarse: i32): i32 {
  let curA = a0Id;
  numLevels = 0;
  totalGridPts = 0;
  totalOpNnz = 0;

  while (numLevels < MAX_LEVELS) {
    const l = numLevels;
    const n = csrRows(curA);
    const nnz = csrNnz(curA);
    const off = (<usize>l) << 2;

    store<i32>(lvlA + off, curA);
    store<i32>(lvlP + off, -1);
    store<i32>(lvlR + off, -1);
    store<u32>(lvlX + off, <u32>arenaAllocF64(n));
    store<u32>(lvlB + off, <u32>arenaAllocF64(n));
    store<u32>(lvlRes + off, <u32>arenaAllocF64(n));

    totalGridPts += n;
    totalOpNnz += nnz;
    numLevels = l + 1;

    if (n <= minCoarse || numLevels >= MAX_LEVELS) break;

    const nCoarse = rugeStuebenCoarsen(curA, theta);
    // Stop coarsening if coarse grid collapsed or coarsening stalled
    if (nCoarse <= 0 || nCoarse >= (n * 85) / 100) break;

    const acId = buildTransferAndCoarseOp(curA);
    store<i32>(lvlP + off, lastPId);
    store<i32>(lvlR + off, lastRId);
    curA = acId;
  }

  return numLevels;
}

// Recursive AMG mu-cycle: gamma = 1 -> V-cycle, gamma = 2 -> W-cycle
export function amgCycle(level: i32, gamma: i32, nu1: i32, nu2: i32): void {
  const aId = levelA(level);
  const xPtr = levelX(level);
  const bPtr = levelB(level);

  // Coarsest level: exact dense LU direct solve (or GS fallback if still large)
  if (level == numLevels - 1) {
    if (csrRows(aId) <= 48) {
      solveCoarseDenseLU(aId, xPtr, bPtr);
    } else {
      smoothGaussSeidelForward(aId, xPtr, bPtr, 8);
      smoothGaussSeidelBackward(aId, xPtr, bPtr, 8);
    }
    return;
  }

  // 1. Pre-smoothing (forward Gauss-Seidel)
  smoothGaussSeidelForward(aId, xPtr, bPtr, nu1);

  // 2. Residual r_l = b_l - A_l * x_l
  const rPtr = levelRes(level);
  csrResidual(aId, bPtr, xPtr, rPtr);

  // 3. Restrict residual b_{l+1} = R_l * r_l
  const nextB = levelB(level + 1);
  const nextX = levelX(level + 1);
  csrSpMV(levelR(level), rPtr, nextB);

  // 4. Zero initial coarse error guess & recursively solve gamma times
  zeroF64(nextX, csrRows(levelA(level + 1)));
  for (let g: i32 = 0; g < gamma; g++) {
    amgCycle(level + 1, gamma, nu1, nu2);
  }

  // 5. Prolongate & correct x_l += P_l * x_{l+1}
  csrSpMVAdd(levelP(level), nextX, xPtr);

  // 6. Post-smoothing (backward Gauss-Seidel for symmetric cycle operator)
  smoothGaussSeidelBackward(aId, xPtr, bPtr, nu2);
}

// Standalone AMG V-cycle (gamma=1) or W-cycle (gamma=2) solver
export function solveStandaloneAMG(
  xOutPtr: usize,
  bInPtr: usize,
  gamma: i32,
  nu1: i32,
  nu2: i32,
  maxIters: i32,
  relTol: f64
): i32 {
  const a0 = levelA(0);
  const n = csrRows(a0);
  const x0 = levelX(0);
  const b0 = levelB(0);
  const r0 = levelRes(0);

  copyF64(x0, xOutPtr, n);
  copyF64(b0, bInPtr, n);

  const bNorm = vecNorm2(b0, n);
  const denom = bNorm > 1.0e-30 ? bNorm : 1.0;

  let iter: i32 = 0;
  let rel: f64 = 1.0;

  for (let k: i32 = 1; k <= maxIters; k++) {
    amgCycle(0, gamma, nu1, nu2);
    csrResidual(a0, b0, x0, r0);
    rel = vecNorm2(r0, n) / denom;
    iter = k;
    if (rel <= relTol) break;
  }

  copyF64(xOutPtr, x0, n);
  lastRelRes = rel;
  return iter;
}

// AMG-Preconditioned Conjugate Gradient (AMG-PCG)
// Uses symmetric AMG V/W-cycle (nu1 forward GS, nu2 backward GS) as preconditioner M^{-1}
export function solveAMGPCG(
  xPtr: usize,
  bPtr: usize,
  gamma: i32,
  maxIters: i32,
  relTol: f64
): i32 {
  const a0 = levelA(0);
  const n = csrRows(a0);
  const x0 = levelX(0);
  const b0 = levelB(0);

  const r = arenaAllocF64(n);
  const z = arenaAllocF64(n);
  const p = arenaAllocF64(n);
  const q = arenaAllocF64(n);

  const bNorm = vecNorm2(bPtr, n);
  const denom = bNorm > 1.0e-30 ? bNorm : 1.0;

  // Initial residual r = b - A * x
  csrResidual(a0, bPtr, xPtr, r);
  let rel = vecNorm2(r, n) / denom;
  if (rel <= relTol) {
    lastRelRes = rel;
    return 0;
  }

  // z = AMG(r)
  zeroF64(x0, n);
  copyF64(b0, r, n);
  amgCycle(0, gamma, 1, 1);
  copyF64(z, x0, n);
  copyF64(p, z, n);

  let rz = vecDot(r, z, n);
  let iter: i32 = 0;

  for (let k: i32 = 1; k <= maxIters; k++) {
    csrSpMV(a0, p, q);
    const pq = vecDot(p, q, n);
    if (Math.abs(pq) < 1.0e-30) break;

    const alpha = rz / pq;
    vecAxpy(xPtr, p, alpha, n);
    vecAxpy(r, q, -alpha, n);

    rel = vecNorm2(r, n) / denom;
    iter = k;
    if (rel <= relTol) break;

    // Preconditioner apply: z = M^{-1} * r
    zeroF64(x0, n);
    copyF64(b0, r, n);
    amgCycle(0, gamma, 1, 1);
    copyF64(z, x0, n);

    const rzNew = vecDot(r, z, n);
    if (Math.abs(rz) < 1.0e-30) break;
    const beta = rzNew / rz;
    vecXpby(p, z, beta, n);
    rz = rzNew;
  }

  lastRelRes = rel;
  return iter;
}
