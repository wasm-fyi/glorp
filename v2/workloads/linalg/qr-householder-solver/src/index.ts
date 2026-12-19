import "./abort";

import {
  arenaAllocF64, arenaReset, FNV_OFFSET, getF64, mix64, quantHash,
  setF64, vecNorm2,
} from "./arena";
import {
  normalEqResidual, orthoErrorThin, qrFormThinQ, qrHouseholderBlockedWY,
  qrReconError, qrSolveLeastSquares,
} from "./qr_wy";

let rngState: u64 = 0;

function splitmix64(): u64 {
  rngState += 0x9E3779B97F4A7C15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function randUniform(): f64 {
  return <f64>(splitmix64() >> 11) * (1.0 / 9007199254740992.0) - 0.5;
}

function runLeastSquaresCase(
  m: i32,
  n: i32,
  nrhs: i32,
  blockSize: i32,
  seed: u64,
  acc: u64
): u64 {
  rngState = seed;
  const aOrig = arenaAllocF64(m * n);
  const aFact = arenaAllocF64(m * n);
  const tau = arenaAllocF64(n);
  const numBlocks = (n + blockSize - 1) / blockSize;
  const tBlocks = arenaAllocF64(numBlocks * blockSize * blockSize);
  const bOrig = arenaAllocF64(m * nrhs);
  const bWork = arenaAllocF64(m * nrhs);
  const xSol = arenaAllocF64(n * nrhs);
  const qMat = arenaAllocF64(m * n);

  // Build column-major overdetermined design matrix (Fourier + polynomial + local coupling)
  for (let j: i32 = 0; j < n; j++) {
    const freq = 0.25 * <f64>(j + 1);
    for (let i: i32 = 0; i < m; i++) {
      const t = <f64>i / <f64>m;
      let val = Math.sin(freq * t * 6.283185307) * 0.6 + Math.cos(0.5 * freq * t * 3.14159265) * 0.4;
      val += 0.25 * randUniform();
      if (i == j) val += 1.8;
      setF64(aOrig, j * m + i, val);
    }
  }
  memory.copy(aFact, aOrig, (<usize>(m * n)) << 3);

  // Build planted noisy RHS: B = A * x_true + noise
  for (let r: i32 = 0; r < nrhs; r++) {
    const xTrueCol = arenaAllocF64(n);
    for (let j: i32 = 0; j < n; j++) {
      setF64(xTrueCol, j, Math.sin(<f64>(j + 1) * 0.31 + <f64>r) + 0.3 * randUniform());
    }
    for (let i: i32 = 0; i < m; i++) {
      let s: f64 = 0.05 * randUniform();
      for (let j: i32 = 0; j < n; j++) {
        s += getF64(aOrig, j * m + i) * getF64(xTrueCol, j);
      }
      setF64(bOrig, r * m + i, s);
    }
  }
  memory.copy(bWork, bOrig, (<usize>(m * nrhs)) << 3);

  qrHouseholderBlockedWY(aFact, m, n, blockSize, tau, tBlocks);
  qrSolveLeastSquares(aFact, m, n, blockSize, tBlocks, bWork, nrhs, xSol);
  qrFormThinQ(aFact, m, n, blockSize, tBlocks, qMat);

  const orthoErr = orthoErrorThin(qMat, m, n);
  const reconErr = qrReconError(aOrig, qMat, aFact, m, n);
  if (orthoErr > 1e-10 || reconErr > 1e-10) {
    return 0xDEAD0001;
  }

  let h = acc;
  h = quantHash(h, orthoErr, 1e13);
  h = quantHash(h, reconErr, 1e13);

  for (let r: i32 = 0; r < nrhs; r++) {
    const bCol = bOrig + ((<usize>(r * m)) << 3);
    const xCol = xSol + ((<usize>(r * n)) << 3);
    const normRes = normalEqResidual(aOrig, xCol, bCol, m, n);
    if (normRes > 1e-10) {
      return 0xDEAD0002;
    }
    h = quantHash(h, normRes, 1e13);
    h = quantHash(h, vecNorm2(xCol, n), 1e8);
    h = quantHash(h, getF64(xSol, r * n), 1e9);
  }

  for (let j: i32 = 0; j < n; j++) {
    h = quantHash(h, getF64(aFact, j * m + j), 1e7);
    h = quantHash(h, getF64(tau, j), 1e9);
  }
  return h;
}

export function benchmark(): u64 {
  arenaReset();
  let acc: u64 = FNV_OFFSET;

  // 1. Primary 96x48 overdetermined least-squares system (block size 12, 2 RHS)
  acc = runLeastSquaresCase(96, 48, 2, 12, 0x51525759_00000001, acc);
  if (acc == 0xDEAD0001 || acc == 0xDEAD0002) return acc;

  // 2. 128x48 multi-RHS least-squares system (block size 16, 4 RHS)
  acc = runLeastSquaresCase(128, 48, 4, 16, 0x51525759_00000002, acc);
  if (acc == 0xDEAD0001 || acc == 0xDEAD0002) return acc;

  // 3. 64x32 overdetermined system (block size 8, 3 RHS)
  acc = runLeastSquaresCase(64, 32, 3, 8, 0x51525759_00000003, acc);
  return acc;
}
