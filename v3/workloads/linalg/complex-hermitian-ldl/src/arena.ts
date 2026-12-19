// Static aligned memory arena for complex Hermitian LDL^H solver (zero GC/runtime overhead)
export const MAX_N: i32 = 64;
const MAT_BYTES: usize = <usize>(MAX_N * MAX_N * 16);
const VEC_BYTES: usize = <usize>(MAX_N * 16);
const PIV_BYTES: usize = <usize>(MAX_N * 4);

// Original A copy (for residual verification), working factored A, RHS b, solution x, work vector
export const A_ORIG_PTR: usize = memory.data(MAT_BYTES);
export const A_FACT_PTR: usize = memory.data(MAT_BYTES);
export const B_VEC_PTR: usize = memory.data(VEC_BYTES);
export const X_VEC_PTR: usize = memory.data(VEC_BYTES);
export const TMP_VEC_PTR: usize = memory.data(VEC_BYTES);
export const PIVOT_PTR: usize = memory.data(PIV_BYTES);

@inline
export function cLoadRe(base: usize, idx: i32): f64 {
  return load<f64>(base + <usize>(idx << 4));
}

@inline
export function cLoadIm(base: usize, idx: i32): f64 {
  return load<f64>(base + <usize>((idx << 4) + 8));
}

@inline
export function cStore(base: usize, idx: i32, re: f64, im: f64): void {
  const off = base + <usize>(idx << 4);
  store<f64>(off, re);
  store<f64>(off + 8, im);
}

@inline
export function matOff(n: i32, row: i32, col: i32): usize {
  return <usize>((row * n + col) << 4);
}

/**
 * Vectorized complex axpy-conjugate subtract over interleaved (re, im) f64x2 lanes
 * using Wasm 3.0 `f64x2.relaxed_nmadd` / `f64x2.relaxed_madd`.
 * Computes row_i[j] -= alpha * conj(row_k[j]) for j in [jStart, jEnd).
 */
export function simdHermitianSubRank1(
  rowIOff: usize,
  rowKOff: usize,
  jStart: i32,
  jEnd: i32,
  alphaRe: f64,
  alphaIm: f64
): void {
  const aReVec = f64x2.splat(alphaRe);
  const aImNegRe = f64x2(-alphaIm, alphaIm);

  for (let j: i32 = jStart; j < jEnd; j++) {
    const offI = rowIOff + <usize>(j << 4);
    const offK = rowKOff + <usize>(j << 4);

    // c_k = (k_re, k_im), conj(c_k) = (k_re, -k_im)
    // alpha * conj(c_k) = (a_re * k_re + a_im * k_im, a_im * k_re - a_re * k_im)
    const ck = v128.load(offK);
    const ckSwap = f64x2.shuffle(ck, ck, 1, 0); // (k_im, k_re)
    const ci = v128.load(offI);

    // First subtract (a_re * k_re, -a_re * k_im) -> wait:
    // Use relaxed_nmadd: ci - a_re * (k_re, -k_im) then add (-a_im * k_im, -a_im * k_re)
    const conjCk = f64x2.mul(ck, f64x2(1.0, -1.0));
    const step1 = f64x2.relaxed_nmadd(aReVec, conjCk, ci);
    const res = f64x2.relaxed_madd(aImNegRe, ckSwap, step1);
    v128.store(offI, res);
  }
}

/**
 * Computes matrix-vector product y = A * x and returns ||A*x - b||_2 / ||b||_2
 * using Wasm 3.0 `f64x2.relaxed_madd`.
 */
export function hermitianRelResidual(n: i32): f64 {
  let errSq: f64 = 0.0;
  let bSq: f64 = 0.0;

  for (let i: i32 = 0; i < n; i++) {
    let accReIm = f64x2.splat(0.0);
    let crossReIm = f64x2.splat(0.0);
    const rowOff = A_ORIG_PTR + <usize>((i * n) << 4);

    for (let j: i32 = 0; j < n; j++) {
      const a = v128.load(rowOff + <usize>(j << 4)); // (ar, ai)
      const x = v128.load(X_VEC_PTR + <usize>(j << 4)); // (xr, xi)
      const xSwap = f64x2.shuffle(x, x, 1, 0); // (xi, xr)

      // (ar*xr, ai*xi) and (ar*xi, ai*xr)
      accReIm = f64x2.relaxed_madd(a, x, accReIm);
      crossReIm = f64x2.relaxed_madd(a, xSwap, crossReIm);
    }

    const sumRe = f64x2.extract_lane(accReIm, 0) - f64x2.extract_lane(accReIm, 1);
    const sumIm = f64x2.extract_lane(crossReIm, 0) + f64x2.extract_lane(crossReIm, 1);

    const br = cLoadRe(B_VEC_PTR, i);
    const bi = cLoadIm(B_VEC_PTR, i);
    const dr = sumRe - br;
    const di = sumIm - bi;

    errSq += dr * dr + di * di;
    bSq += br * br + bi * bi;
  }

  return Math.sqrt(errSq) / (bSq > 1e-24 ? Math.sqrt(bSq) : 1.0);
}
