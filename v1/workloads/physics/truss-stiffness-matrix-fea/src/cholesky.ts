import { BAND_STRIDE, bandK, dispVec, forceVec, tmpVec } from "./truss";

/**
 * In-place symmetric banded Cholesky factorization K = L * L^T.
 * Stores L in the lower-banded buffer `bandK` (stride = BAND_STRIDE).
 */
export function bandedCholeskyFactorize(ndof: i32, bw: i32): bool {
  for (let i: i32 = 0; i < ndof; i++) {
    const jStart = i - bw > 0 ? i - bw : 0;
    const rowBase = i * BAND_STRIDE;

    for (let j: i32 = jStart; j < i; j++) {
      let sum = unchecked(bandK[rowBase + (i - j)]);
      const jBase = j * BAND_STRIDE;
      for (let k: i32 = jStart; k < j; k++) {
        sum -= unchecked(bandK[rowBase + (i - k)]) * unchecked(bandK[jBase + (j - k)]);
      }
      const ljj = unchecked(bandK[jBase]);
      unchecked((bandK[rowBase + (i - j)] = sum / ljj));
    }

    let diag = unchecked(bandK[rowBase]);
    for (let k: i32 = jStart; k < i; k++) {
      const lik = unchecked(bandK[rowBase + (i - k)]);
      diag -= lik * lik;
    }
    if (diag <= 1e-12) return false;
    unchecked((bandK[rowBase] = Math.sqrt(diag)));
  }
  return true;
}

/**
 * Solves L * L^T * dispVec = forceVec using banded forward and backward substitution.
 */
export function bandedCholeskySolve(ndof: i32, bw: i32): void {
  // Forward substitution: L * tmpVec = forceVec
  for (let i: i32 = 0; i < ndof; i++) {
    let sum = unchecked(forceVec[i]);
    const kStart = i - bw > 0 ? i - bw : 0;
    const rowBase = i * BAND_STRIDE;
    for (let k: i32 = kStart; k < i; k++) {
      sum -= unchecked(bandK[rowBase + (i - k)]) * unchecked(tmpVec[k]);
    }
    unchecked((tmpVec[i] = sum / unchecked(bandK[rowBase])));
  }

  // Backward substitution: L^T * dispVec = tmpVec
  for (let i: i32 = ndof - 1; i >= 0; i--) {
    let sum = unchecked(tmpVec[i]);
    const rEnd = i + bw < ndof - 1 ? i + bw : ndof - 1;
    for (let r: i32 = i + 1; r <= rEnd; r++) {
      sum -= unchecked(bandK[r * BAND_STRIDE + (r - i)]) * unchecked(dispVec[r]);
    }
    unchecked((dispVec[i] = sum / unchecked(bandK[i * BAND_STRIDE])));
  }
}
