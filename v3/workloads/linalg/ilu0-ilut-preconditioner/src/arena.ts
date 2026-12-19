// Static aligned memory arena for sparse CSR matrices, ILU(0), ILUT(p, tau), and Krylov solvers
export const MAX_N: i32 = 1024;
export const MAX_NNZ_A: i32 = 16384;
export const MAX_NNZ_LU: i32 = 32768;
export const MAX_KRYLOV: i32 = 24;

// CSR matrix A
export const A_ROWPTR: usize = memory.data(<usize>((MAX_N + 1) << 2));
export const A_COLIDX: usize = memory.data(<usize>(MAX_NNZ_A << 2));
export const A_VALUES: usize = memory.data(<usize>(MAX_NNZ_A << 3));

// ILU(0) in-place factor copy
export const ILU0_VALUES: usize = memory.data(<usize>(MAX_NNZ_A << 3));
export const ILU0_DIAG: usize = memory.data(<usize>(MAX_N << 2));

// ILUT L (strictly lower CSR) and U (upper CSR with diagonal first)
export const L_ROWPTR: usize = memory.data(<usize>((MAX_N + 1) << 2));
export const L_COLIDX: usize = memory.data(<usize>(MAX_NNZ_LU << 2));
export const L_VALUES: usize = memory.data(<usize>(MAX_NNZ_LU << 3));

export const U_ROWPTR: usize = memory.data(<usize>((MAX_N + 1) << 2));
export const U_COLIDX: usize = memory.data(<usize>(MAX_NNZ_LU << 2));
export const U_VALUES: usize = memory.data(<usize>(MAX_NNZ_LU << 3));

// ILUT row workspace (scatter array, active column map, min-heap, candidate buffers)
export const W_DENSE: usize = memory.data(<usize>(MAX_N << 3));
export const JR_MAP: usize = memory.data(<usize>(MAX_N << 2));
export const HEAP_IDX: usize = memory.data(<usize>(MAX_N << 2));
export const CAND_COL: usize = memory.data(<usize>(MAX_N << 2));
export const CAND_VAL: usize = memory.data(<usize>(MAX_N << 3));

// Solver vectors (b, x, r, r0, p, v, s, t, z, y, plus GMRES Arnoldi basis V[0..MAX_KRYLOV+1])
export const VEC_B: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_X: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_R: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_R0: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_P: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_V: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_S: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_T: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_Y: usize = memory.data(<usize>(MAX_N << 3));
export const VEC_Z: usize = memory.data(<usize>(MAX_N << 3));

export const GMRES_V: usize = memory.data(<usize>((MAX_KRYLOV + 1) * MAX_N * 8));
export const GMRES_H: usize = memory.data(<usize>((MAX_KRYLOV + 1) * MAX_KRYLOV * 8));
export const GMRES_CS: usize = memory.data(<usize>(MAX_KRYLOV * 8));
export const GMRES_SN: usize = memory.data(<usize>(MAX_KRYLOV * 8));
export const GMRES_G: usize = memory.data(<usize>((MAX_KRYLOV + 1) * 8));

/**
 * Vector dot product using Wasm 3.0 `f64x2.relaxed_madd`.
 */
export function vecDotRelaxed(aPtr: usize, bPtr: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  while (i + 1 < n) {
    const off = <usize>(i << 3);
    acc = f64x2.relaxed_madd(v128.load(aPtr + off), v128.load(bPtr + off), acc);
    i += 2;
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < n) {
    const off = <usize>(i << 3);
    sum += load<f64>(aPtr + off) * load<f64>(bPtr + off);
  }
  return sum;
}

/**
 * Vector AXPY: y[i] += alpha * x[i] using Wasm 3.0 `f64x2.relaxed_madd`.
 */
export function vecAxpyRelaxed(yPtr: usize, xPtr: usize, alpha: f64, n: i32): void {
  const aVec = f64x2.splat(alpha);
  let i: i32 = 0;
  while (i + 1 < n) {
    const off = <usize>(i << 3);
    const xv = v128.load(xPtr + off);
    const yv = v128.load(yPtr + off);
    v128.store(yPtr + off, f64x2.relaxed_madd(aVec, xv, yv));
    i += 2;
  }
  if (i < n) {
    const off = <usize>(i << 3);
    store<f64>(yPtr + off, load<f64>(yPtr + off) + alpha * load<f64>(xPtr + off));
  }
}

export function vecNorm2(ptr: usize, n: i32): f64 {
  return Math.sqrt(vecDotRelaxed(ptr, ptr, n));
}
