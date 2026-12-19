//! Grote-Huckle adaptive SPAI preconditioner construction and preconditioned BiCGSTAB solver.

use crate::csr::{CscMatrix, CsrMatrix};
use crate::qr_local::solve_local_qr;
use crate::simd_ops;
use smallvec::SmallVec;

pub struct SpaiConfig {
    pub eps: f64,
    pub max_aug_steps: usize,
    pub max_nnz_per_col: usize,
    pub add_per_step: usize,
}

pub struct SpaiStats {
    pub mean_res_norm: f64,
    pub max_res_norm: f64,
    pub total_nnz: usize,
}

/// Computes an explicit right preconditioner `M` in CSC format minimizing `||A*M - I||_F`
/// independently for each column `k = 0..n`.
pub fn build_spai(a_csr: &CsrMatrix, a_csc: &CscMatrix, cfg: &SpaiConfig) -> (CscMatrix, SpaiStats) {
    let n = a_csr.nrows;
    let mut m_col_ptr = Vec::with_capacity(n + 1);
    let mut m_row_idx = Vec::with_capacity(n * 8);
    let mut m_values = Vec::with_capacity(n * 8);
    m_col_ptr.push(0);

    let mut row_mark = vec![0u32; n];
    let mut col_mark = vec![0u32; n];
    let mut cand_mark = vec![0u32; n];
    let mut res_dense = vec![0.0f64; n];
    let mut stamp = 1u32;

    let mut sum_res = 0.0;
    let mut max_res = 0.0f64;

    for k in 0..n {
        // Initial column pattern J_k: diagonal + immediate nonzero column entries of A[:, k] (capped)
        stamp += 1;
        let mut pattern_j: SmallVec<[usize; 24]> = SmallVec::new();
        col_mark[k] = stamp;
        pattern_j.push(k);
        let cs = a_csc.col_ptr[k];
        let ce = a_csc.col_ptr[k + 1];
        for &r in &a_csc.row_idx[cs..ce] {
            if col_mark[r] != stamp && pattern_j.len() < 4 {
                col_mark[r] = stamp;
                pattern_j.push(r);
            }
        }
        pattern_j.sort_unstable();

        stamp += 1;
        let mut res_stamp = stamp;
        let mut best_qr = solve_local_qr(a_csr, a_csc, k, &pattern_j, &mut row_mark, res_stamp);

        for _step in 0..cfg.max_aug_steps {
            if best_qr.res_norm2 <= cfg.eps || pattern_j.len() >= cfg.max_nnz_per_col {
                break;
            }

            // Scatter residual into dense lookup for O(nnz(A[:, j])) candidate scoring
            for (&r, &rv) in best_qr.res_rows.iter().zip(best_qr.res_vals.iter()) {
                res_dense[r] = rv;
            }

            // Collect candidate columns J_tilde connected to nonzero residual rows
            stamp += 1;
            let mut candidates: SmallVec<[(usize, f64); 32]> = SmallVec::new();
            for (&r, &rv) in best_qr.res_rows.iter().zip(best_qr.res_vals.iter()) {
                if libm::fabs(rv) <= 1e-13 {
                    continue;
                }
                let rs = a_csr.row_ptr[r];
                let re = a_csr.row_ptr[r + 1];
                for &c in &a_csr.col_idx[rs..re] {
                    if cand_mark[c] != stamp && pattern_j.binary_search(&c).is_err() {
                        cand_mark[c] = stamp;
                        // Score candidate column c: rho_c^2 = (r^T A[:, c])^2 / ||A[:, c]||_2^2
                        let ac_s = a_csc.col_ptr[c];
                        let ac_e = a_csc.col_ptr[c + 1];
                        let mut dot_ra = 0.0;
                        for p in ac_s..ac_e {
                            let row_idx = a_csc.row_idx[p];
                            if row_mark[row_idx] == res_stamp {
                                dot_ra += res_dense[row_idx] * a_csc.values[p];
                            }
                        }
                        let col_n2 = a_csc.col_norm2_sq(c);
                        if col_n2 > 1e-24 {
                            let rho_sq = (dot_ra * dot_ra) / col_n2;
                            if rho_sq > 1e-18 {
                                candidates.push((c, rho_sq));
                            }
                        }
                    }
                }
            }

            // Clear dense residual scratchpad
            for &r in &best_qr.res_rows {
                res_dense[r] = 0.0;
            }

            if candidates.is_empty() {
                break;
            }

            // Sort candidates by descending rho_sq (tie-break by column index for determinism)
            candidates.sort_unstable_by(|a, b| {
                b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0))
            });

            let room = cfg.max_nnz_per_col - pattern_j.len();
            let take = cfg.add_per_step.min(room).min(candidates.len());
            for i in 0..take {
                pattern_j.push(candidates[i].0);
            }
            pattern_j.sort_unstable();

            stamp += 1;
            res_stamp = stamp;
            best_qr = solve_local_qr(a_csr, a_csc, k, &pattern_j, &mut row_mark, res_stamp);
        }

        // Emit column k entries of M
        for (&j, &val) in pattern_j.iter().zip(best_qr.coeffs.iter()) {
            if libm::fabs(val) > 1e-14 {
                m_row_idx.push(j);
                m_values.push(val);
            }
        }
        m_col_ptr.push(m_values.len());
        sum_res += best_qr.res_norm2;
        if best_qr.res_norm2 > max_res {
            max_res = best_qr.res_norm2;
        }
    }

    let total_nnz = m_values.len();
    let m_csc = CscMatrix {
        nrows: n,
        ncols: n,
        col_ptr: m_col_ptr,
        row_idx: m_row_idx,
        values: m_values,
    };
    let stats = SpaiStats {
        mean_res_norm: sum_res / (n as f64),
        max_res_norm: max_res,
        total_nnz,
    };
    (m_csc, stats)
}

/// Right-preconditioned BiCGSTAB solver for `A * x = b` using `M` (`A * M * u = b`, `x = M * u`).
/// Returns `(iters, relative_residual, x)`.
pub fn solve_right_preconditioned_bicgstab(
    a: &CsrMatrix,
    m: &CsrMatrix,
    b: &[f64],
    tol: f64,
    max_iters: usize,
) -> (usize, f64, Vec<f64>) {
    let n = a.nrows;
    let mut x = vec![0.0f64; n];
    let mut r = b.to_vec();
    let r_hat = b.to_vec();
    let mut p = vec![0.0f64; n];
    let mut v = vec![0.0f64; n];
    let mut s = vec![0.0f64; n];
    let mut t = vec![0.0f64; n];
    let mut y = vec![0.0f64; n];
    let mut z = vec![0.0f64; n];

    let b_norm = libm::sqrt(simd_ops::norm2_sq_f64(b)).max(1e-15);
    let mut rho_prev = 1.0;
    let mut alpha = 1.0;
    let mut omega = 1.0;
    let mut iters = 0usize;

    for k in 1..=max_iters {
        iters = k;
        let rho = simd_ops::dot_f64(&r_hat, &r);
        if libm::fabs(rho) < 1e-30 {
            break;
        }
        let beta = (rho / rho_prev) * (alpha / omega);
        for i in 0..n {
            p[i] = r[i] + beta * (p[i] - omega * v[i]);
        }

        m.spmv(&p, &mut y);
        a.spmv(&y, &mut v);

        let denom = simd_ops::dot_f64(&r_hat, &v);
        if libm::fabs(denom) < 1e-30 {
            break;
        }
        alpha = rho / denom;
        for i in 0..n {
            s[i] = r[i] - alpha * v[i];
        }

        let s_norm = libm::sqrt(simd_ops::norm2_sq_f64(&s));
        if s_norm / b_norm < tol {
            simd_ops::axpy_f64(alpha, &y, &mut x);
            break;
        }

        m.spmv(&s, &mut z);
        a.spmv(&z, &mut t);

        let tt = simd_ops::norm2_sq_f64(&t);
        if tt < 1e-30 {
            break;
        }
        omega = simd_ops::dot_f64(&t, &s) / tt;
        for i in 0..n {
            x[i] += alpha * y[i] + omega * z[i];
            r[i] = s[i] - omega * t[i];
        }

        let r_norm = libm::sqrt(simd_ops::norm2_sq_f64(&r));
        if r_norm / b_norm < tol || libm::fabs(omega) < 1e-30 {
            break;
        }
        rho_prev = rho;
    }

    // Compute exact true residual ||A*x - b|| / ||b||
    let mut ax = vec![0.0f64; n];
    a.spmv(&x, &mut ax);
    for i in 0..n {
        ax[i] -= b[i];
    }
    let true_rel = libm::sqrt(simd_ops::norm2_sq_f64(&ax)) / b_norm;
    (iters, true_rel, x)
}
