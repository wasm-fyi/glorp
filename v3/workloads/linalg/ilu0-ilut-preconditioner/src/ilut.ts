import {
  A_COLIDX,
  A_ROWPTR,
  A_VALUES,
  CAND_COL,
  CAND_VAL,
  HEAP_IDX,
  JR_MAP,
  L_COLIDX,
  L_ROWPTR,
  L_VALUES,
  U_COLIDX,
  U_ROWPTR,
  U_VALUES,
  VEC_Y,
  W_DENSE,
} from "./arena";

// Binary min-heap over HEAP_IDX[0..heapLen) for ascending lower-column elimination
function minHeapPush(heapLen: i32, col: i32): i32 {
  let idx = heapLen;
  store<i32>(HEAP_IDX + <usize>(idx << 2), col);
  while (idx > 0) {
    const parent = (idx - 1) >> 1;
    const pCol = load<i32>(HEAP_IDX + <usize>(parent << 2));
    if (pCol <= col) break;
    store<i32>(HEAP_IDX + <usize>(idx << 2), pCol);
    store<i32>(HEAP_IDX + <usize>(parent << 2), col);
    idx = parent;
  }
  return heapLen + 1;
}

function minHeapPop(heapLen: i32): i32 {
  const newLen = heapLen - 1;
  if (newLen > 0) {
    const last = load<i32>(HEAP_IDX + <usize>(newLen << 2));
    let idx: i32 = 0;
    while (true) {
      const left = (idx << 1) + 1;
      if (left >= newLen) break;
      const right = left + 1;
      let smallest = left;
      let sVal = load<i32>(HEAP_IDX + <usize>(left << 2));
      if (right < newLen) {
        const rVal = load<i32>(HEAP_IDX + <usize>(right << 2));
        if (rVal < sVal) {
          smallest = right;
          sVal = rVal;
        }
      }
      if (last <= sVal) break;
      store<i32>(HEAP_IDX + <usize>(idx << 2), sVal);
      idx = smallest;
    }
    store<i32>(HEAP_IDX + <usize>(idx << 2), last);
  }
  return newLen;
}

/**
 * Min-heap selection by |val| to retain at most the `p` largest-magnitude entries
 * from `count` candidates in (CAND_COL, CAND_VAL).
 */
function heapSelectTopP(count: i32, p: i32): i32 {
  if (count <= p) return count;
  if (p <= 0) return 0;

  // Maintain a min-heap of size `p` in slots [0..p) by |CAND_VAL|
  for (let i: i32 = 0; i < p; i++) {
    let idx = i;
    while (idx > 0) {
      const par = (idx - 1) >> 1;
      const aCur = Math.abs(load<f64>(CAND_VAL + <usize>(idx << 3)));
      const aPar = Math.abs(load<f64>(CAND_VAL + <usize>(par << 3)));
      if (aPar <= aCur) break;
      const tc = load<i32>(CAND_COL + <usize>(idx << 2));
      const tv = load<f64>(CAND_VAL + <usize>(idx << 3));
      store<i32>(CAND_COL + <usize>(idx << 2), load<i32>(CAND_COL + <usize>(par << 2)));
      store<f64>(CAND_VAL + <usize>(idx << 3), load<f64>(CAND_VAL + <usize>(par << 3)));
      store<i32>(CAND_COL + <usize>(par << 2), tc);
      store<f64>(CAND_VAL + <usize>(par << 3), tv);
      idx = par;
    }
  }

  for (let i: i32 = p; i < count; i++) {
    const candMag = Math.abs(load<f64>(CAND_VAL + <usize>(i << 3)));
    const minMag = Math.abs(load<f64>(CAND_VAL));
    if (candMag > minMag) {
      // Replace root and sift down
      store<i32>(CAND_COL, load<i32>(CAND_COL + <usize>(i << 2)));
      store<f64>(CAND_VAL, load<f64>(CAND_VAL + <usize>(i << 3)));
      let idx: i32 = 0;
      while (true) {
        const left = (idx << 1) + 1;
        if (left >= p) break;
        const right = left + 1;
        let sm = left;
        let smMag = Math.abs(load<f64>(CAND_VAL + <usize>(left << 3)));
        if (right < p) {
          const rMag = Math.abs(load<f64>(CAND_VAL + <usize>(right << 3)));
          if (rMag < smMag) {
            sm = right;
            smMag = rMag;
          }
        }
        const curMag = Math.abs(load<f64>(CAND_VAL + <usize>(idx << 3)));
        if (curMag <= smMag) break;
        const tc = load<i32>(CAND_COL + <usize>(idx << 2));
        const tv = load<f64>(CAND_VAL + <usize>(idx << 3));
        store<i32>(CAND_COL + <usize>(idx << 2), load<i32>(CAND_COL + <usize>(sm << 2)));
        store<f64>(CAND_VAL + <usize>(idx << 3), load<f64>(CAND_VAL + <usize>(sm << 3)));
        store<i32>(CAND_COL + <usize>(sm << 2), tc);
        store<f64>(CAND_VAL + <usize>(sm << 3), tv);
        idx = sm;
      }
    }
  }
  return p;
}

function sortCandidatesByCol(count: i32): void {
  for (let i: i32 = 1; i < count; i++) {
    const keyCol = load<i32>(CAND_COL + <usize>(i << 2));
    const keyVal = load<f64>(CAND_VAL + <usize>(i << 3));
    let j = i - 1;
    while (j >= 0 && load<i32>(CAND_COL + <usize>(j << 2)) > keyCol) {
      store<i32>(CAND_COL + <usize>((j + 1) << 2), load<i32>(CAND_COL + <usize>(j << 2)));
      store<f64>(CAND_VAL + <usize>((j + 1) << 3), load<f64>(CAND_VAL + <usize>(j << 3)));
      j--;
    }
    store<i32>(CAND_COL + <usize>((j + 1) << 2), keyCol);
    store<f64>(CAND_VAL + <usize>((j + 1) << 3), keyVal);
  }
}

/**
 * Builds threshold incomplete LU preconditioner ILUT(p, tau) in CSR factor arrays L and U.
 * Returns total factor nnz = nnz(L) + nnz(U).
 */
export function buildILUT(n: i32, lfil: i32, tau: f64): i32 {
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(JR_MAP + <usize>(i << 2), -1);
    store<f64>(W_DENSE + <usize>(i << 3), 0.0);
  }

  let lNnz: i32 = 0;
  let uNnz: i32 = 0;
  store<i32>(L_ROWPTR, 0);
  store<i32>(U_ROWPTR, 0);

  for (let i: i32 = 0; i < n; i++) {
    const rowStart = load<i32>(A_ROWPTR + <usize>(i << 2));
    const rowEnd = load<i32>(A_ROWPTR + <usize>((i + 1) << 2));

    let rowNormSq: f64 = 0.0;
    let heapLen: i32 = 0;
    let upperCount: i32 = 0;

    // Scatter row i of A into W_DENSE and partition into lower (heap) and upper (list)
    for (let k: i32 = rowStart; k < rowEnd; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      const val = load<f64>(A_VALUES + <usize>(k << 3));
      rowNormSq += val * val;
      store<f64>(W_DENSE + <usize>(col << 3), val);
      store<i32>(JR_MAP + <usize>(col << 2), 1);
      if (col < i) {
        heapLen = minHeapPush(heapLen, col);
      } else if (col > i) {
        store<i32>(CAND_COL + <usize>(upperCount << 2), col);
        upperCount++;
      }
    }

    const rowNorm = Math.sqrt(rowNormSq);
    const tol = tau * (rowNorm > 1e-16 ? rowNorm : 1.0);

    // Track kept L multipliers in separate tail slots of CAND_COL/CAND_VAL?
    // Store kept L entries directly starting at L_COLIDX + lNnz (or sort via CAND buffers after loop)
    let lRowCount: i32 = 0;
    const lBase = lNnz;

    // Left-looking/IKJ elimination in strictly ascending k < i via min-heap
    while (heapLen > 0) {
      const k = load<i32>(HEAP_IDX);
      heapLen = minHeapPop(heapLen);

      const wk = load<f64>(W_DENSE + <usize>(k << 3));
      // U[k, k] is always the first entry of row k in U
      const uStart = load<i32>(U_ROWPTR + <usize>(k << 2));
      const uEnd = load<i32>(U_ROWPTR + <usize>((k + 1) << 2));
      const ukk = load<f64>(U_VALUES + <usize>(uStart << 3));
      const mult = wk / ukk;

      // Drop rule 1 on L multiplier
      if (Math.abs(mult) < tol) {
        store<f64>(W_DENSE + <usize>(k << 3), 0.0);
        store<i32>(JR_MAP + <usize>(k << 2), -1);
        continue;
      }

      // Record multiplier temporarily in L arrays (will filter top-p below)
      store<i32>(L_COLIDX + <usize>((lBase + lRowCount) << 2), k);
      store<f64>(L_VALUES + <usize>((lBase + lRowCount) << 3), mult);
      lRowCount++;

      // Subtract mult * U[k, j] for j > k
      for (let jPos: i32 = uStart + 1; jPos < uEnd; jPos++) {
        const jCol = load<i32>(U_COLIDX + <usize>(jPos << 2));
        const uVal = load<f64>(U_VALUES + <usize>(jPos << 3));
        const delta = -mult * uVal;

        if (load<i32>(JR_MAP + <usize>(jCol << 2)) < 0) {
          // New fill-in entry
          store<i32>(JR_MAP + <usize>(jCol << 2), 1);
          store<f64>(W_DENSE + <usize>(jCol << 3), delta);
          if (jCol < i) {
            heapLen = minHeapPush(heapLen, jCol);
          } else if (jCol > i) {
            store<i32>(CAND_COL + <usize>(upperCount << 2), jCol);
            upperCount++;
          }
        } else {
          store<f64>(W_DENSE + <usize>(jCol << 3), load<f64>(W_DENSE + <usize>(jCol << 3)) + delta);
        }
      }

      store<f64>(W_DENSE + <usize>(k << 3), 0.0);
      store<i32>(JR_MAP + <usize>(k << 2), -1);
    }

    // Handle U row i FIRST while upper indices live in CAND_COL[0..upperCount)
    // Filter upper entries by |w| >= tol
    let uKept: i32 = 0;
    for (let idx: i32 = 0; idx < upperCount; idx++) {
      const col = load<i32>(CAND_COL + <usize>(idx << 2));
      const val = load<f64>(W_DENSE + <usize>(col << 3));
      store<f64>(W_DENSE + <usize>(col << 3), 0.0);
      store<i32>(JR_MAP + <usize>(col << 2), -1);
      if (Math.abs(val) >= tol) {
        store<i32>(CAND_COL + <usize>(uKept << 2), col);
        store<f64>(CAND_VAL + <usize>(uKept << 3), val);
        uKept++;
      }
    }
    const uFinal = heapSelectTopP(uKept, lfil);
    sortCandidatesByCol(uFinal);

    // Emit diagonal U[i, i] first (safeguarded if zero)
    let diagVal = load<f64>(W_DENSE + <usize>(i << 3));
    store<f64>(W_DENSE + <usize>(i << 3), 0.0);
    store<i32>(JR_MAP + <usize>(i << 2), -1);
    if (Math.abs(diagVal) < 1e-12) {
      diagVal = diagVal >= 0.0 ? 1e-6 * (rowNorm + 1.0) : -1e-6 * (rowNorm + 1.0);
    }
    store<i32>(U_COLIDX + <usize>(uNnz << 2), i);
    store<f64>(U_VALUES + <usize>(uNnz << 3), diagVal);
    uNnz++;

    for (let idx: i32 = 0; idx < uFinal; idx++) {
      store<i32>(U_COLIDX + <usize>(uNnz << 2), load<i32>(CAND_COL + <usize>(idx << 2)));
      store<f64>(U_VALUES + <usize>(uNnz << 3), load<f64>(CAND_VAL + <usize>(idx << 3)));
      uNnz++;
    }
    store<i32>(U_ROWPTR + <usize>((i + 1) << 2), uNnz);

    // Now apply top-p selection to L row i if lRowCount > lfil
    let lFinal = lRowCount;
    if (lRowCount > lfil) {
      for (let idx: i32 = 0; idx < lRowCount; idx++) {
        store<i32>(CAND_COL + <usize>(idx << 2), load<i32>(L_COLIDX + <usize>((lBase + idx) << 2)));
        store<f64>(CAND_VAL + <usize>(idx << 3), load<f64>(L_VALUES + <usize>((lBase + idx) << 3)));
      }
      lFinal = heapSelectTopP(lRowCount, lfil);
      sortCandidatesByCol(lFinal);
      for (let idx: i32 = 0; idx < lFinal; idx++) {
        store<i32>(L_COLIDX + <usize>((lBase + idx) << 2), load<i32>(CAND_COL + <usize>(idx << 2)));
        store<f64>(L_VALUES + <usize>((lBase + idx) << 3), load<f64>(CAND_VAL + <usize>(idx << 3)));
      }
    }
    lNnz += lFinal;
    store<i32>(L_ROWPTR + <usize>((i + 1) << 2), lNnz);
  }

  return lNnz + uNnz;
}

/**
 * Applies ILUT preconditioner: solves L * y = r, then U * z = y.
 */
export function applyILUT(n: i32, rPtr: usize, zPtr: usize): void {
  // Forward solve: L * y = r (unit diagonal)
  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(L_ROWPTR + <usize>(i << 2));
    const end = load<i32>(L_ROWPTR + <usize>((i + 1) << 2));
    let sum = load<f64>(rPtr + <usize>(i << 3));
    for (let k: i32 = start; k < end; k++) {
      const col = load<i32>(L_COLIDX + <usize>(k << 2));
      sum -= load<f64>(L_VALUES + <usize>(k << 3)) * load<f64>(VEC_Y + <usize>(col << 3));
    }
    store<f64>(VEC_Y + <usize>(i << 3), sum);
  }

  // Backward solve: U * z = y (U[i, i] stored at U_ROWPTR[i])
  for (let i: i32 = n - 1; i >= 0; i--) {
    const start = load<i32>(U_ROWPTR + <usize>(i << 2));
    const end = load<i32>(U_ROWPTR + <usize>((i + 1) << 2));
    let sum = load<f64>(VEC_Y + <usize>(i << 3));
    for (let k: i32 = start + 1; k < end; k++) {
      const col = load<i32>(U_COLIDX + <usize>(k << 2));
      sum -= load<f64>(U_VALUES + <usize>(k << 3)) * load<f64>(zPtr + <usize>(col << 3));
    }
    const uii = load<f64>(U_VALUES + <usize>(start << 3));
    store<f64>(zPtr + <usize>(i << 3), sum / uii);
  }
}
