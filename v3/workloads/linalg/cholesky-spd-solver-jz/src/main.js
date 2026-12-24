// Cholesky L*L^T factorization and triangular solve on a 64x64 SPD linear system.
const N = 64;

const matA = new Float64Array(N * N);
const matL = new Float64Array(N * N);
const rhsB = new Float64Array(N);
const vecY = new Float64Array(N);
const vecX = new Float64Array(N);

function buildSpdSystem() {
  // Construct a symmetric positive-definite diagonally dominant matrix A and RHS b
  for (let i = 0; i < N; i++) {
    let rowSum = 0.0;
    for (let j = 0; j < N; j++) {
      if (i === j) continue;
      const d = i > j ? i - j : j - i;
      const val = ((i + j) & 1 ? -1.0 : 1.0) / (d * d + 2.0);
      matA[i * N + j] = val;
      rowSum += Math.abs(val);
    }
    matA[i * N + i] = rowSum + 2.5 + (i % 7) * 0.25;
    rhsB[i] = Math.sin((i + 1) * 0.37) * 10.0 + ((i % 5) - 2) * 1.5;
  }
}

function __workloadChecksum() {
  buildSpdSystem();

  for (let i = 0; i < N * N; i++) matL[i] = 0.0;

  // Cholesky-Banachiewicz factorization: A = L * L^T
  for (let i = 0; i < N; i++) {
    const rowI = i * N;
    for (let j = 0; j <= i; j++) {
      const rowJ = j * N;
      let sum = matA[rowI + j];
      for (let k = 0; k < j; k++) {
        sum -= matL[rowI + k] * matL[rowJ + k];
      }
      if (i === j) {
        matL[rowI + j] = Math.sqrt(sum);
      } else {
        matL[rowI + j] = sum / matL[rowJ + j];
      }
    }
  }

  // Forward substitution: L * y = b
  for (let i = 0; i < N; i++) {
    const rowI = i * N;
    let sum = rhsB[i];
    for (let k = 0; k < i; k++) {
      sum -= matL[rowI + k] * vecY[k];
    }
    vecY[i] = sum / matL[rowI + i];
  }

  // Backward substitution: L^T * x = y
  for (let i = N - 1; i >= 0; i--) {
    let sum = vecY[i];
    for (let k = i + 1; k < N; k++) {
      sum -= matL[k * N + i] * vecX[k];
    }
    vecX[i] = sum / matL[i * N + i];
  }

  // Verify L2 residual ||A*x - b||_2 and hash solution vector
  let res2 = 0.0;
  let hash = 2166136261 >>> 0;
  for (let i = 0; i < N; i++) {
    const rowI = i * N;
    let ax = 0.0;
    for (let j = 0; j < N; j++) {
      ax += matA[rowI + j] * vecX[j];
    }
    const diff = ax - rhsB[i];
    res2 += diff * diff;

    const q = Math.floor((vecX[i] + 100.0) * 10000.0) | 0;
    hash = Math.imul(hash ^ (q & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((q >>> 16) & 0xffff), 16777619) >>> 0;
  }

  const resOk = Math.sqrt(res2) < 1e-8 ? 1 : 0;
  hash = Math.imul(hash ^ resOk, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
