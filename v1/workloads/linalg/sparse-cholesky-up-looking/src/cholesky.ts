import { MAX_N, MAX_NNZ_L, ai, ap, ax, matN } from "./csc";
import { computeEtree, computePostorder, ereach, reachStack } from "./etree";

// Row-wise CSR storage for strictly lower-triangular entries of L (j < i)
export const lp = new StaticArray<i32>(MAX_N + 1);
export const li = new StaticArray<i32>(MAX_NNZ_L);
export const lx = new StaticArray<f64>(MAX_NNZ_L);
// Diagonal entries L[k, k]
export const ldiag = new StaticArray<f64>(MAX_N);

// Dense scatter workspace x[0..n-1]
const workX = new StaticArray<f64>(MAX_N);

export let lNNZ: i32 = 0;
export let lastTreeDepth: i32 = 0;

/// Up-looking sparse Cholesky factorization A = L * L^T.
/// Traverses rows k = 0..n-1, computing each row's sparsity pattern via ereach(k)
/// and solving L[0:k-1, 0:k-1] * x = A[0:k-1, k] over the sparse pattern.
export function upLookingCholesky(): bool {
  const n = matN;
  lastTreeDepth = computeEtree();
  computePostorder();

  for (let i: i32 = 0; i < n; i++) {
    unchecked((workX[i] = 0.0));
    unchecked((ldiag[i] = 0.0));
  }
  unchecked((lp[0] = 0));

  let nzCount: i32 = 0;

  for (let k: i32 = 0; k < n; k++) {
    const top = ereach(k);

    // Scatter column k of upper A into workX[i] for i < k; extract diagonal A[k, k]
    let d: f64 = 0.0;
    const aStart = unchecked(ap[k]);
    const aEnd = unchecked(ap[k + 1]);
    for (let p: i32 = aStart; p < aEnd; p++) {
      const i = unchecked(ai[p]);
      const v = unchecked(ax[p]);
      if (i == k) {
        d = v;
      } else if (i < k) {
        unchecked((workX[i] = v));
      }
    }

    // Sparse forward solve over topological pattern reachStack[top .. n-1]
    for (let idx: i32 = top; idx < n; idx++) {
      const i = unchecked(reachStack[idx]);
      let xi = unchecked(workX[i]);
      const rStart = unchecked(lp[i]);
      const rEnd = unchecked(lp[i + 1]);
      for (let q: i32 = rStart; q < rEnd; q++) {
        const j = unchecked(li[q]);
        xi -= unchecked(lx[q]) * unchecked(workX[j]);
      }
      const lki = xi / unchecked(ldiag[i]);
      unchecked((workX[i] = lki));
    }

    // Store row k of L and update diagonal d = A[k,k] - sum(L[k,i]^2)
    for (let idx: i32 = top; idx < n; idx++) {
      const i = unchecked(reachStack[idx]);
      const lki = unchecked(workX[i]);
      unchecked((workX[i] = 0.0));
      if (lki != 0.0) {
        unchecked((li[nzCount] = i));
        unchecked((lx[nzCount] = lki));
        nzCount++;
        d -= lki * lki;
      }
    }
    if (d <= 0.0) {
      return false;
    }
    unchecked((ldiag[k] = Math.sqrt(d)));
    unchecked((lp[k + 1] = nzCount));
  }

  lNNZ = nzCount + n;
  return true;
}

/// Solves L * L^T * x = b using row-wise L and diagonal ldiag.
export function choleskySolve(b: StaticArray<f64>, x: StaticArray<f64>): void {
  const n = matN;
  // Forward substitution: L * y = b
  for (let i: i32 = 0; i < n; i++) {
    let sum = unchecked(b[i]);
    const rStart = unchecked(lp[i]);
    const rEnd = unchecked(lp[i + 1]);
    for (let q: i32 = rStart; q < rEnd; q++) {
      sum -= unchecked(lx[q]) * unchecked(x[unchecked(li[q])]);
    }
    unchecked((x[i] = sum / unchecked(ldiag[i])));
  }

  // Backward substitution: L^T * x = y (row scatter from n-1 down to 0)
  for (let i: i32 = n - 1; i >= 0; i--) {
    const xi = unchecked(x[i]) / unchecked(ldiag[i]);
    unchecked((x[i] = xi));
    const rStart = unchecked(lp[i]);
    const rEnd = unchecked(lp[i + 1]);
    for (let q: i32 = rStart; q < rEnd; q++) {
      const j = unchecked(li[q]);
      unchecked((x[j] = unchecked(x[j]) - unchecked(lx[q]) * xi));
    }
  }
}
