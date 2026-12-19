import {
  A_COLIDX,
  A_ROWPTR,
  A_VALUES,
  ILU0_DIAG,
  ILU0_VALUES,
  JR_MAP,
  VEC_Y,
} from "./arena";

/**
 * Computes zero-fill incomplete LU factorization ILU(0) in-place on CSR pattern of A.
 * Stores factored L (strictly lower, unit diag) and U (upper + diag) into ILU0_VALUES
 * and diagonal slot indices into ILU0_DIAG.
 */
export function buildILU0(n: i32): void {
  const nnz = load<i32>(A_ROWPTR + <usize>(n << 2));
  memory.copy(ILU0_VALUES, A_VALUES, <usize>(nnz << 3));

  // Initialize workspace index map JR_MAP[0..n) = -1
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(JR_MAP + <usize>(i << 2), -1);
  }

  for (let i: i32 = 0; i < n; i++) {
    const rowStart = load<i32>(A_ROWPTR + <usize>(i << 2));
    const rowEnd = load<i32>(A_ROWPTR + <usize>((i + 1) << 2));

    let diagIdx: i32 = -1;
    for (let k: i32 = rowStart; k < rowEnd; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      store<i32>(JR_MAP + <usize>(col << 2), k);
      if (col == i) diagIdx = k;
    }
    store<i32>(ILU0_DIAG + <usize>(i << 2), diagIdx);

    // IKJ elimination over columns k < i in row i
    for (let kPos: i32 = rowStart; kPos < rowEnd; kPos++) {
      const k = load<i32>(A_COLIDX + <usize>(kPos << 2));
      if (k >= i) break;

      const ukkIdx = load<i32>(ILU0_DIAG + <usize>(k << 2));
      const ukk = load<f64>(ILU0_VALUES + <usize>(ukkIdx << 3));
      const safeUkk = Math.abs(ukk) > 1e-14 ? ukk : (ukk >= 0.0 ? 1e-14 : -1e-14);

      const lik = load<f64>(ILU0_VALUES + <usize>(kPos << 3)) / safeUkk;
      store<f64>(ILU0_VALUES + <usize>(kPos << 3), lik);

      const kRowEnd = load<i32>(A_ROWPTR + <usize>((k + 1) << 2));
      for (let jPos: i32 = ukkIdx + 1; jPos < kRowEnd; jPos++) {
        const jCol = load<i32>(A_COLIDX + <usize>(jPos << 2));
        const ijPos = load<i32>(JR_MAP + <usize>(jCol << 2));
        if (ijPos >= 0) {
          const oldVal = load<f64>(ILU0_VALUES + <usize>(ijPos << 3));
          const ukj = load<f64>(ILU0_VALUES + <usize>(jPos << 3));
          store<f64>(ILU0_VALUES + <usize>(ijPos << 3), oldVal - lik * ukj);
        }
      }
    }

    // Clear JR_MAP for row i
    for (let k: i32 = rowStart; k < rowEnd; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      store<i32>(JR_MAP + <usize>(col << 2), -1);
    }
  }
}

/**
 * Applies ILU(0) preconditioner: solves (L * U) * z = r.
 */
export function applyILU0(n: i32, rPtr: usize, zPtr: usize): void {
  // Forward solve: L * y = r
  for (let i: i32 = 0; i < n; i++) {
    const rowStart = load<i32>(A_ROWPTR + <usize>(i << 2));
    const diagIdx = load<i32>(ILU0_DIAG + <usize>(i << 2));
    let sum = load<f64>(rPtr + <usize>(i << 3));
    for (let k: i32 = rowStart; k < diagIdx; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      sum -= load<f64>(ILU0_VALUES + <usize>(k << 3)) * load<f64>(VEC_Y + <usize>(col << 3));
    }
    store<f64>(VEC_Y + <usize>(i << 3), sum);
  }

  // Backward solve: U * z = y
  for (let i: i32 = n - 1; i >= 0; i--) {
    const diagIdx = load<i32>(ILU0_DIAG + <usize>(i << 2));
    const rowEnd = load<i32>(A_ROWPTR + <usize>((i + 1) << 2));
    let sum = load<f64>(VEC_Y + <usize>(i << 3));
    for (let k: i32 = diagIdx + 1; k < rowEnd; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      sum -= load<f64>(ILU0_VALUES + <usize>(k << 3)) * load<f64>(zPtr + <usize>(col << 3));
    }
    const uii = load<f64>(ILU0_VALUES + <usize>(diagIdx << 3));
    const safeUii = Math.abs(uii) > 1e-14 ? uii : (uii >= 0.0 ? 1e-14 : -1e-14);
    store<f64>(zPtr + <usize>(i << 3), sum / safeUii);
  }
}
