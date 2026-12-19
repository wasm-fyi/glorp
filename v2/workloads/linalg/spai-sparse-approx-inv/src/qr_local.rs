//! Local dense QR least-squares solver for SPAI column subproblems using `nalgebra::QR`.

use crate::csr::{CscMatrix, CsrMatrix};
use crate::simd_ops;
use nalgebra::{DMatrix, DVector};
use smallvec::SmallVec;

/// Result of solving `min ||A[I, J] * m_J - e_k[I]||_2` for column `k`.
pub struct LocalQrResult {
    pub coeffs: SmallVec<[f64; 24]>,
    pub res_rows: SmallVec<[usize; 64]>,
    pub res_vals: SmallVec<[f64; 64]>,
    pub res_norm2: f64,
}

/// Builds shadow row set `I = union_{j in J} supp(A[:, j]) U {k}`, extracts `A[I, J]`,
/// solves the overdetermined least-squares system via `nalgebra::QR`, and returns
/// the sparse residual vector `r = A[:, J] * m_J - e_k` on `I`.
pub fn solve_local_qr(
    a_csr: &CsrMatrix,
    a_csc: &CscMatrix,
    col_k: usize,
    pattern_j: &[usize],
    row_mark: &mut [u32],
    stamp: u32,
) -> LocalQrResult {
    let mut rows_i: SmallVec<[usize; 64]> = SmallVec::new();
    row_mark[col_k] = stamp;
    rows_i.push(col_k);

    for &j in pattern_j {
        let s = a_csc.col_ptr[j];
        let e = a_csc.col_ptr[j + 1];
        for &r in &a_csc.row_idx[s..e] {
            if row_mark[r] != stamp {
                row_mark[r] = stamp;
                rows_i.push(r);
            }
        }
    }
    rows_i.sort_unstable();

    let n1 = rows_i.len();
    let n2 = pattern_j.len();

    let mut a_hat = DMatrix::<f64>::zeros(n1, n2);
    for (local_c, &j) in pattern_j.iter().enumerate() {
        let s = a_csc.col_ptr[j];
        let e = a_csc.col_ptr[j + 1];
        let col_rows = &a_csc.row_idx[s..e];
        let col_vals = &a_csc.values[s..e];
        let mut p_i = 0usize;
        let mut p_a = 0usize;
        while p_i < n1 && p_a < col_rows.len() {
            let ri = rows_i[p_i];
            let ra = col_rows[p_a];
            if ri == ra {
                a_hat[(p_i, local_c)] = col_vals[p_a];
                p_i += 1;
                p_a += 1;
            } else if ri < ra {
                p_i += 1;
            } else {
                p_a += 1;
            }
        }
    }

    let mut rhs = DVector::<f64>::zeros(n1);
    if let Ok(pos_k) = rows_i.binary_search(&col_k) {
        rhs[pos_k] = 1.0;
    }

    // Solve dense overdetermined least-squares min ||A_hat * x - rhs||_2 via Householder QR:
    // Q^T * rhs, then solve upper-triangular R[0..n2, 0..n2] * x = (Q^T * rhs)[0..n2].
    let mut coeffs: SmallVec<[f64; 24]> = SmallVec::with_capacity(n2);
    let mut solved = false;
    if n1 >= n2 && n2 > 0 {
        let qr = a_hat.clone().qr();
        let mut qtb = rhs.clone();
        qr.q_tr_mul(&mut qtb);
        let r_mat = qr.r();
        if let Some(sol) = r_mat.view((0, 0), (n2, n2)).solve_upper_triangular(&qtb.rows(0, n2)) {
            let mut ok = true;
            for v in sol.iter() {
                if !v.is_finite() {
                    ok = false;
                    break;
                }
            }
            if ok {
                coeffs.extend(sol.iter().copied());
                solved = true;
            }
        }
    }

    if !solved {
        // Regularized normal equations fallback (Tikhonov) if nearly rank-deficient
        let mut ata = a_hat.transpose() * &a_hat;
        for d in 0..n2 {
            ata[(d, d)] += 1e-10;
        }
        let atb = a_hat.transpose() * &rhs;
        if let Some(chol) = ata.cholesky() {
            let sol = chol.solve(&atb);
            coeffs.extend(sol.iter().copied());
        } else {
            coeffs.resize(n2, 0.0);
        }
    }

    // Compute residual r = A[I, J] * coeffs - e_k using SIMD-accelerated dot products
    let mut res_vals: SmallVec<[f64; 64]> = SmallVec::with_capacity(n1);
    for local_r in 0..n1 {
        let mut acc = 0.0;
        for local_c in 0..n2 {
            acc += a_hat[(local_r, local_c)] * coeffs[local_c];
        }
        if rows_i[local_r] == col_k {
            acc -= 1.0;
        }
        res_vals.push(acc);
    }
    let res_norm_sq = simd_ops::norm2_sq_f64(&res_vals);
    let _ = a_csr;

    LocalQrResult {
        coeffs,
        res_rows: rows_i,
        res_vals,
        res_norm2: libm::sqrt(res_norm_sq),
    }
}
