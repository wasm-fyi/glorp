// Integrated Dense + Sparse Linear Algebra Suite (AssemblyScript Wasm 2.0)
// Chains Dense LU / QR / Francis Real Schur / Jacobi SVD -> CSR Ruge-Stueben AMG + GMRES
// -> Randomized SVD Matrix Compression & 4D Tensor-Train (TT-SVD) Decomposition.

import "./abort";

import {
  arenaAllocF64, arenaAllocI32, arenaReset, arenaRestore, arenaSave,
  FNV_OFFSET, getF64, hashF64, hashU64, matMul, rngNormal, rngSeed, rngUniform,
  setF64, vecCopy, vecNorm2,
} from "./arena";
import {
  frobeniusDiff, jacobiSvd, linearResidualNorm, luFactor, luSolve,
  orthoError, qrThinHouseholder, schurEquivError, schurFrancisQr,
} from "./dense";
import {
  amgSetup, buildAnisotropicPdeCsr, csrResetTable, csrSpMV,
  getAmgLevelNnz, getAmgLevelRows, gmresAmgSolve,
} from "./sparse_amg";
import { runRandomizedSvd, runTensorTrainSvd } from "./tensor_rand";

export function benchmark(): u64 {
  arenaReset();
  csrResetTable();
  rngSeed(0x6c696e616c677632); // "linalgv2"

  let h: u64 = FNV_OFFSET;

  // =========================================================================
  // Stage 1: Dense LU, Householder QR, Francis Real Schur QR, and Jacobi SVD
  // =========================================================================
  const nDense: i32 = 28;
  const aDense = arenaAllocF64(nDense * nDense);
  const bDense = arenaAllocF64(nDense);
  for (let i: i32 = 0; i < nDense; i++) {
    for (let j: i32 = 0; j < nDense; j++) {
      let val = 0.25 * rngUniform() + 0.15 / (1.0 + <f64>Math.abs(i - j));
      if (i == j) val += 3.2;
      else if (j == i + 1) val += 0.45;
      else if (i == j + 1) val -= 0.35;
      setF64(aDense, i * nDense + j, val);
    }
    setF64(bDense, i, 1.0 + 0.5 * rngUniform());
  }

  // 1a. Partial-pivoting LU solve
  const mark1 = arenaSave();
  const aLu = arenaAllocF64(nDense * nDense);
  const piv = arenaAllocI32(nDense);
  const xLu = arenaAllocF64(nDense);
  vecCopy(aLu, aDense, nDense * nDense);
  const swaps = luFactor(aLu, piv, nDense);
  luSolve(aLu, piv, bDense, xLu, nDense);
  const luRes = linearResidualNorm(aDense, xLu, bDense, nDense);
  h = hashU64(h, <u64>swaps);
  h = hashF64(h, luRes);
  h = hashF64(h, vecNorm2(xLu, nDense));
  arenaRestore(mark1);

  // 1b. Thin Householder QR
  const mark2 = arenaSave();
  const qQr = arenaAllocF64(nDense * nDense);
  const rQr = arenaAllocF64(nDense * nDense);
  const qrProd = arenaAllocF64(nDense * nDense);
  qrThinHouseholder(aDense, qQr, rQr, nDense, nDense);
  matMul(qrProd, qQr, rQr, nDense, nDense, nDense);
  const qrReconErr = frobeniusDiff(aDense, qrProd, nDense * nDense);
  const qrOrthoErr = orthoError(qQr, nDense, nDense);
  h = hashF64(h, qrReconErr);
  h = hashF64(h, qrOrthoErr);
  arenaRestore(mark2);

  // 1c. Upper-Hessenberg + Francis Real Schur QR
  const mark3 = arenaSave();
  const sSchur = arenaAllocF64(nDense * nDense);
  const qSchur = arenaAllocF64(nDense * nDense);
  vecCopy(sSchur, aDense, nDense * nDense);
  const schurIters = schurFrancisQr(sSchur, qSchur, nDense);
  const schurErr = schurEquivError(aDense, qSchur, sSchur, nDense);
  let schurTrace: f64 = 0.0;
  for (let i: i32 = 0; i < nDense; i++) {
    schurTrace += getF64(sSchur, i * nDense + i);
  }
  h = hashU64(h, <u64>schurIters);
  h = hashF64(h, schurErr);
  h = hashF64(h, schurTrace);
  arenaRestore(mark3);

  // 1d. One-sided Jacobi SVD (retain singular values & right vectors to chain downstream)
  const uSvd = arenaAllocF64(nDense * nDense);
  const sSvd = arenaAllocF64(nDense);
  const vSvd = arenaAllocF64(nDense * nDense);
  const svdSweeps = jacobiSvd(aDense, uSvd, sSvd, vSvd, nDense, nDense, 16);
  const sigmaMax = getF64(sSvd, 0);
  const sigmaMin = getF64(sSvd, nDense - 1);
  const condEst = sigmaMin > 1e-12 ? sigmaMax / sigmaMin : sigmaMax;
  h = hashU64(h, <u64>svdSweeps);
  h = hashF64(h, sigmaMax);
  h = hashF64(h, sigmaMin);
  h = hashF64(h, condEst);

  // =========================================================================
  // Stage 2: Sparse CSR Ruge-Stueben AMG + Right-Preconditioned GMRES(16)
  // =========================================================================
  const gridNx: i32 = 20;
  const gridNy: i32 = 20;
  const nSparse = gridNx * gridNy;
  // Chain dense spectral condition ratio into PDE anisotropy & Helmholtz shift
  const anisoRatio = 1.0 + 0.12 * Math.min(condEst, 10.0);
  const diagShift = 0.05 + 0.01 * (sigmaMin / (sigmaMax + 1e-9));

  const aCsrId = buildAnisotropicPdeCsr(gridNx, gridNy, anisoRatio, diagShift);
  const numLevels = amgSetup(aCsrId);
  h = hashU64(h, <u64>numLevels);
  for (let lvl: i32 = 0; lvl < numLevels; lvl++) {
    h = hashU64(h, <u64>(getAmgLevelRows(lvl) * 100003 + getAmgLevelNnz(lvl)));
  }

  const bSparse = arenaAllocF64(nSparse);
  const xSparse = arenaAllocF64(nSparse);
  const rSparse = arenaAllocF64(nSparse);
  for (let i: i32 = 0; i < nSparse; i++) {
    // Seed RHS from dense SVD right singular vector & smooth spatial forcing
    const sv = getF64(uSvd, (i % nDense) * nDense + (i / nDense) % nDense);
    setF64(bSparse, i, 1.0 + 0.5 * sv + 0.1 * rngUniform());
  }

  const gmresIters = gmresAmgSolve(aCsrId, bSparse, xSparse, 16, 4, 1e-9);
  csrSpMV(aCsrId, xSparse, rSparse);
  for (let i: i32 = 0; i < nSparse; i++) {
    setF64(rSparse, i, getF64(bSparse, i) - getF64(rSparse, i));
  }
  const trueRes = vecNorm2(rSparse, nSparse);
  const solNorm = vecNorm2(xSparse, nSparse);
  h = hashU64(h, <u64>gmresIters);
  h = hashF64(h, trueRes);
  h = hashF64(h, solNorm);

  // =========================================================================
  // Stage 3: Randomized SVD Compression & 4D Tensor-Train (TT-SVD)
  // =========================================================================
  const rm: i32 = 48;
  const rn: i32 = 48;
  const trueRank: i32 = 8;
  const mark4 = arenaSave();
  const mRand = arenaAllocF64(rm * rn);
  const leftF = arenaAllocF64(rm * trueRank);
  const rightF = arenaAllocF64(trueRank * rn);

  for (let i: i32 = 0; i < rm; i++) {
    for (let r: i32 = 0; r < trueRank; r++) {
      const decay = 1.0 / (1.0 + 0.65 * <f64>r);
      const coupled = getF64(xSparse, (i * trueRank + r) % nSparse);
      setF64(leftF, i * trueRank + r, decay * (rngNormal() + 0.25 * coupled));
    }
  }
  for (let r: i32 = 0; r < trueRank; r++) {
    for (let j: i32 = 0; j < rn; j++) {
      setF64(rightF, r * rn + j, rngNormal());
    }
  }
  matMul(mRand, leftF, rightF, rm, trueRank, rn);
  // Add small full-rank perturbation
  for (let i: i32 = 0; i < rm * rn; i++) {
    setF64(mRand, i, getF64(mRand, i) + 0.015 * rngNormal());
  }

  h = runRandomizedSvd(rm, rn, 10, 6, mRand, h);
  arenaRestore(mark4);

  // 4D Tensor-Train (TT-SVD) decomposition & contraction seeded by AMG-GMRES solution
  h = runTensorTrainSvd(xSparse, nSparse, h);

  return h;
}
