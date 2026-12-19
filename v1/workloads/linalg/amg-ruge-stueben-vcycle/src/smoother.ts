// Symmetric Gauss-Seidel Smoothers & Coarsest-Level Dense LU Direct Solver (Partial Pivoting)

import { arenaAllocF64, arenaMark, arenaRewind, zeroF64 } from "./arena";
import { csrColIdx, csrDiagInv, csrRowPtr, csrRows, csrVal } from "./csr";

// Forward Gauss-Seidel relaxation: sweeps i = 0 .. n-1
export function smoothGaussSeidelForward(aId: i32, xPtr: usize, bPtr: usize, sweeps: i32): void {
  const n = csrRows(aId);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);
  const di = csrDiagInv(aId);

  for (let s: i32 = 0; s < sweeps; s++) {
    for (let i: i32 = 0; i < n; i++) {
      const start = load<i32>(rp + ((<usize>i) << 2));
      const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
      let rhs: f64 = load<f64>(bPtr + ((<usize>i) << 3));
      for (let p: i32 = start; p < end; p++) {
        const j = load<i32>(ci + ((<usize>p) << 2));
        if (j != i) {
          rhs -= load<f64>(vl + ((<usize>p) << 3)) * load<f64>(xPtr + ((<usize>j) << 3));
        }
      }
      store<f64>(xPtr + ((<usize>i) << 3), rhs * load<f64>(di + ((<usize>i) << 3)));
    }
  }
}

// Backward Gauss-Seidel relaxation: sweeps i = n-1 .. 0
// Paired with forward pre-smoothing, makes the AMG cycle symmetric for PCG!
export function smoothGaussSeidelBackward(aId: i32, xPtr: usize, bPtr: usize, sweeps: i32): void {
  const n = csrRows(aId);
  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);
  const di = csrDiagInv(aId);

  for (let s: i32 = 0; s < sweeps; s++) {
    for (let i: i32 = n - 1; i >= 0; i--) {
      const start = load<i32>(rp + ((<usize>i) << 2));
      const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
      let rhs: f64 = load<f64>(bPtr + ((<usize>i) << 3));
      for (let p: i32 = start; p < end; p++) {
        const j = load<i32>(ci + ((<usize>p) << 2));
        if (j != i) {
          rhs -= load<f64>(vl + ((<usize>p) << 3)) * load<f64>(xPtr + ((<usize>j) << 3));
        }
      }
      store<f64>(xPtr + ((<usize>i) << 3), rhs * load<f64>(di + ((<usize>i) << 3)));
    }
  }
}

// Exact dense Gaussian elimination with partial pivoting on coarsest AMG level (n <= 40)
export function solveCoarseDenseLU(aId: i32, xPtr: usize, bPtr: usize): void {
  const n = csrRows(aId);
  if (n <= 0) return;

  const mark = arenaMark();
  const mat = arenaAllocF64(n * n);
  const rhs = arenaAllocF64(n);
  zeroF64(mat, n * n);

  const rp = csrRowPtr(aId);
  const ci = csrColIdx(aId);
  const vl = csrVal(aId);

  for (let i: i32 = 0; i < n; i++) {
    store<f64>(rhs + ((<usize>i) << 3), load<f64>(bPtr + ((<usize>i) << 3)));
    const start = load<i32>(rp + ((<usize>i) << 2));
    const end = load<i32>(rp + ((<usize>(i + 1)) << 2));
    const rowOff = i * n;
    for (let p: i32 = start; p < end; p++) {
      const j = load<i32>(ci + ((<usize>p) << 2));
      store<f64>(mat + ((<usize>(rowOff + j)) << 3), load<f64>(vl + ((<usize>p) << 3)));
    }
  }

  // Forward elimination with partial pivoting
  for (let k: i32 = 0; k < n; k++) {
    let pivRow = k;
    let pivVal = Math.abs(load<f64>(mat + ((<usize>(k * n + k)) << 3)));
    for (let i: i32 = k + 1; i < n; i++) {
      const v = Math.abs(load<f64>(mat + ((<usize>(i * n + k)) << 3)));
      if (v > pivVal) {
        pivVal = v;
        pivRow = i;
      }
    }

    if (pivVal < 1.0e-30) continue;

    if (pivRow != k) {
      const kOff = k * n;
      const pOff = pivRow * n;
      for (let j: i32 = k; j < n; j++) {
        const s1 = mat + ((<usize>(kOff + j)) << 3);
        const s2 = mat + ((<usize>(pOff + j)) << 3);
        const tmp = load<f64>(s1);
        store<f64>(s1, load<f64>(s2));
        store<f64>(s2, tmp);
      }
      const r1 = rhs + ((<usize>k) << 3);
      const r2 = rhs + ((<usize>pivRow) << 3);
      const rTmp = load<f64>(r1);
      store<f64>(r1, load<f64>(r2));
      store<f64>(r2, rTmp);
    }

    const diag = load<f64>(mat + ((<usize>(k * n + k)) << 3));
    const invDiag = 1.0 / diag;
    const rhsK = load<f64>(rhs + ((<usize>k) << 3));

    for (let i: i32 = k + 1; i < n; i++) {
      const iOff = i * n;
      const factor = load<f64>(mat + ((<usize>(iOff + k)) << 3)) * invDiag;
      if (factor == 0.0) continue;
      store<f64>(mat + ((<usize>(iOff + k)) << 3), 0.0);
      for (let j: i32 = k + 1; j < n; j++) {
        const dst = mat + ((<usize>(iOff + j)) << 3);
        store<f64>(dst, load<f64>(dst) - factor * load<f64>(mat + ((<usize>(k * n + j)) << 3)));
      }
      const rSlot = rhs + ((<usize>i) << 3);
      store<f64>(rSlot, load<f64>(rSlot) - factor * rhsK);
    }
  }

  // Back substitution
  for (let i: i32 = n - 1; i >= 0; i--) {
    let sum = load<f64>(rhs + ((<usize>i) << 3));
    const iOff = i * n;
    for (let j: i32 = i + 1; j < n; j++) {
      sum -= load<f64>(mat + ((<usize>(iOff + j)) << 3)) * load<f64>(xPtr + ((<usize>j) << 3));
    }
    const diag = load<f64>(mat + ((<usize>(iOff + i)) << 3));
    store<f64>(xPtr + ((<usize>i) << 3), Math.abs(diag) > 1.0e-30 ? sum / diag : 0.0);
  }

  arenaRewind(mark);
}
