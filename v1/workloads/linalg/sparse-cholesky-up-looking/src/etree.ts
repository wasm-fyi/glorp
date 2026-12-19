import { MAX_N, ai, ap, matN } from "./csc";

export const etreeParent = new StaticArray<i32>(MAX_N);
export const etreeAnc = new StaticArray<i32>(MAX_N);
export const postOrder = new StaticArray<i32>(MAX_N);
export const reachStack = new StaticArray<i32>(MAX_N);
export const reachMark = new StaticArray<i32>(MAX_N);

// Postorder iterative DFS helper arrays
const childHead = new StaticArray<i32>(MAX_N);
const siblingNext = new StaticArray<i32>(MAX_N);
const dfsStack = new StaticArray<i32>(MAX_N);

/// Computes the elimination tree of symmetric matrix A (stored upper-triangular in CSC)
/// using path compression in near-linear O(nnz(A) * alpha(n)) time.
export function computeEtree(): i32 {
  const n = matN;
  for (let k: i32 = 0; k < n; k++) {
    unchecked((etreeParent[k] = -1));
    unchecked((etreeAnc[k] = -1));
    unchecked((reachMark[k] = -1));
  }

  for (let k: i32 = 0; k < n; k++) {
    const start = unchecked(ap[k]);
    const end = unchecked(ap[k + 1]);
    for (let p: i32 = start; p < end; p++) {
      let i = unchecked(ai[p]);
      if (i >= k) break;
      while (i != -1 && i < k) {
        const inext = unchecked(etreeAnc[i]);
        unchecked((etreeAnc[i] = k));
        if (inext == -1) {
          unchecked((etreeParent[i] = k));
        }
        i = inext;
      }
    }
  }

  // Compute maximum tree depth as a structural metric
  let maxDepth: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    let d: i32 = 0;
    let cur: i32 = i;
    while (unchecked(etreeParent[cur]) != -1) {
      cur = unchecked(etreeParent[cur]);
      d++;
    }
    if (d > maxDepth) maxDepth = d;
  }
  return maxDepth;
}

/// Computes post-ordering of the elimination tree.
export function computePostorder(): void {
  const n = matN;
  for (let j: i32 = 0; j < n; j++) {
    unchecked((childHead[j] = -1));
  }
  for (let j: i32 = n - 1; j >= 0; j--) {
    const p = unchecked(etreeParent[j]);
    if (p != -1) {
      unchecked((siblingNext[j] = unchecked(childHead[p])));
      unchecked((childHead[p] = j));
    }
  }
  let k: i32 = 0;
  for (let j: i32 = 0; j < n; j++) {
    if (unchecked(etreeParent[j]) != -1) continue;
    let top: i32 = 0;
    unchecked((dfsStack[0] = j));
    while (top >= 0) {
      const p = unchecked(dfsStack[top]);
      const c = unchecked(childHead[p]);
      if (c == -1) {
        top--;
        unchecked((postOrder[k++] = p));
      } else {
        unchecked((childHead[p] = unchecked(siblingNext[c])));
        top++;
        unchecked((dfsStack[top] = c));
      }
    }
  }
}

/// Finds the nonzero pattern of row k of L via elimination tree reachability
/// from the nonzeros of A(0:k-1, k). Places topological order into reachStack[top..n-1].
/// Returns `top`.
export function ereach(k: i32): i32 {
  const n = matN;
  let top: i32 = n;
  unchecked((reachMark[k] = k));

  const start = unchecked(ap[k]);
  const end = unchecked(ap[k + 1]);
  for (let p: i32 = start; p < end; p++) {
    let i = unchecked(ai[p]);
    if (i >= k) break;
    let len: i32 = 0;
    while (i != -1 && unchecked(reachMark[i]) != k) {
      unchecked((reachStack[len++] = i));
      unchecked((reachMark[i] = k));
      i = unchecked(etreeParent[i]);
    }
    while (len > 0) {
      top--;
      len--;
      unchecked((reachStack[top] = unchecked(reachStack[len])));
    }
  }
  return top;
}
