use alloc::vec;
use alloc::vec::Vec;
use libm::{cos, fabs, hypot, sin, sqrt};

use crate::csr::{dot, norm2, CsrMatrix};

/// Implicit QL algorithm with Wilkinson shifts for m x m symmetric tridiagonal matrix.
/// `d` holds diagonal (sorted ascending on exit), `e[0..m-1]` holds off-diagonal,
/// and `z` (row-major m x m) receives eigenvectors.
pub fn tridiagonal_ql(d: &mut [f64], e_in: &[f64], z: &mut [f64]) -> bool {
    let m = d.len();
    if m == 0 {
        return true;
    }
    for i in 0..m {
        for j in 0..m {
            z[i * m + j] = if i == j { 1.0 } else { 0.0 };
        }
    }
    if m == 1 {
        return true;
    }

    let mut e = vec![0.0; m];
    for i in 0..(m - 1) {
        e[i] = e_in[i];
    }
    e[m - 1] = 0.0;

    for l in 0..m {
        let mut iter = 0;
        loop {
            let mut mm = l;
            while mm < m - 1 {
                let dd = fabs(d[mm]) + fabs(d[mm + 1]);
                if fabs(e[mm]) <= 1e-15 * dd + 1e-30 {
                    break;
                }
                mm += 1;
            }
            if mm == l {
                break;
            }
            iter += 1;
            if iter > 60 {
                return false;
            }

            let mut g = (d[l + 1] - d[l]) / (2.0 * e[l]);
            let r = hypot(g, 1.0);
            g = d[mm] - d[l] + e[l] / (g + if g >= 0.0 { r } else { -r });

            let mut s = 1.0;
            let mut c = 1.0;
            let mut p = 0.0;

            let mut i = mm;
            let mut broke_early = false;
            while i > l {
                i -= 1;
                let f = s * e[i];
                let b = c * e[i];
                let r2 = hypot(f, g);
                e[i + 1] = r2;
                if r2 == 0.0 {
                    d[i + 1] -= p;
                    e[mm] = 0.0;
                    broke_early = true;
                    break;
                }
                s = f / r2;
                c = g / r2;
                g = d[i + 1] - p;
                let rr = (d[i] - g) * s + 2.0 * c * b;
                p = s * rr;
                d[i + 1] = g + p;
                g = c * rr - b;

                for k in 0..m {
                    let t = z[k * m + (i + 1)];
                    z[k * m + (i + 1)] = s * z[k * m + i] + c * t;
                    z[k * m + i] = c * z[k * m + i] - s * t;
                }
            }
            if broke_early {
                continue;
            }
            d[l] -= p;
            e[l] = g;
            e[mm] = 0.0;
        }
    }

    // Sort eigenvalues ascending and permute columns of z
    for i in 0..(m - 1) {
        let mut k = i;
        let mut p = d[i];
        for j in (i + 1)..m {
            if d[j] < p {
                k = j;
                p = d[j];
            }
        }
        if k != i {
            d[k] = d[i];
            d[i] = p;
            for r in 0..m {
                z.swap(r * m + i, r * m + k);
            }
        }
    }
    true
}

pub struct LanczosResult {
    pub steps: usize,
    pub reorth_events: usize,
    pub smallest: Vec<f64>,
    pub largest: Vec<f64>,
    pub max_residual: f64,
}

/// Lanczos tridiagonalization with Parlett-Scott selective reorthogonalization.
/// Reorthogonalizes the Lanczos residual vector against only those converged/semi-converged
/// Ritz vectors whose error bound beta_j * |Z_{j,i}| <= sqrt(eps) * ||T_j||.
pub fn lanczos_selective_reorth(
    a: &CsrMatrix,
    k_each: usize,
    max_steps: usize,
    tol: f64,
) -> Option<LanczosResult> {
    let n = a.n;
    let m_cap = max_steps.min(n);
    let norm_a = a.frobenius_norm();
    let sqrt_eps = sqrt(2.220446049250313e-16);

    // Column-major Lanczos basis Q[0..m_cap+1]
    let mut q_basis: Vec<Vec<f64>> = Vec::with_capacity(m_cap + 1);
    let mut q0 = vec![0.0; n];
    for i in 0..n {
        let fi = (i + 1) as f64;
        q0[i] = sin(0.37 * fi) + 0.5 * cos(0.71 * fi);
    }
    let n0 = norm2(&q0);
    for v in &mut q0 {
        *v /= n0;
    }
    q_basis.push(q0);

    let mut alpha = Vec::with_capacity(m_cap);
    let mut beta = Vec::with_capacity(m_cap);
    let mut w = vec![0.0; n];
    let mut ritz_y = vec![0.0; n];
    let mut reorth_events = 0usize;

    // Periodic check stride for Parlett-Scott Ritz monitor
    let check_stride = 2usize;
    let mut final_m = 0usize;
    let mut final_evals = Vec::new();
    let mut final_z = Vec::new();

    for j in 0..m_cap {
        a.spmv(&q_basis[j], &mut w);
        if j > 0 {
            let bj_prev = beta[j - 1];
            let q_prev = &q_basis[j - 1];
            for i in 0..n {
                w[i] -= bj_prev * q_prev[i];
            }
        }

        let aj = dot(&q_basis[j], &w);
        alpha.push(aj);
        let q_cur = &q_basis[j];
        for i in 0..n {
            w[i] -= aj * q_cur[i];
        }

        // One local reorthogonalization step against q_j (and q_{j-1}) to keep 3-term stability
        let corr_cur = dot(q_cur, &w);
        alpha[j] += corr_cur;
        for i in 0..n {
            w[i] -= corr_cur * q_cur[i];
        }

        let mut bj = norm2(&w);
        let cur_m = j + 1;

        // Parlett-Scott selective reorthogonalization check
        if cur_m >= 6 && (cur_m % check_stride == 0 || cur_m == m_cap || bj < 1e-13) {
            let mut d = alpha.clone();
            let mut z = vec![0.0; cur_m * cur_m];
            let mut e_sub = vec![0.0; cur_m.saturating_sub(1)];
            for t in 0..e_sub.len() {
                e_sub[t] = beta[t];
            }
            if !tridiagonal_ql(&mut d, &e_sub, &mut z) {
                return None;
            }

            let mut t_norm2 = 0.0;
            for &av in &alpha {
                t_norm2 += av * av;
            }
            for &bv in &e_sub {
                t_norm2 += 2.0 * bv * bv;
            }
            let t_norm = sqrt(t_norm2).max(1.0);
            let sel_thresh = sqrt_eps * t_norm;

            // Selectively reorthogonalize w against any Ritz vector whose bottom component
            // triggers Parlett-Scott orthogonality loss warning: bj * |Z_{cur_m-1, i}| <= sqrt(eps)*||T||
            let mut triggered = false;
            for col in 0..cur_m {
                let err_est = bj * fabs(z[(cur_m - 1) * cur_m + col]);
                if err_est <= sel_thresh {
                    triggered = true;
                    reorth_events += 1;
                    for r in 0..n {
                        ritz_y[r] = 0.0;
                    }
                    for row in 0..cur_m {
                        let coeff = z[row * cur_m + col];
                        if fabs(coeff) > 1e-16 {
                            let qrow = &q_basis[row];
                            for r in 0..n {
                                ritz_y[r] += coeff * qrow[r];
                            }
                        }
                    }
                    let yn = norm2(&ritz_y);
                    if yn > 1e-15 {
                        let proj = dot(&ritz_y, &w) / (yn * yn);
                        for r in 0..n {
                            w[r] -= proj * ritz_y[r];
                        }
                    }
                }
            }
            if triggered {
                // Re-orthogonalize against q_cur as well after selective projections
                let c2 = dot(&q_basis[j], &w);
                for r in 0..n {
                    w[r] -= c2 * q_basis[j][r];
                }
                bj = norm2(&w);
            }

            // Check convergence of k_each smallest & k_each largest Ritz values
            if cur_m >= 2 * k_each {
                let mut worst_est = 0.0;
                for idx in 0..k_each {
                    let e_lo = bj * fabs(z[(cur_m - 1) * cur_m + idx]) / norm_a;
                    let e_hi = bj * fabs(z[(cur_m - 1) * cur_m + (cur_m - 1 - idx)]) / norm_a;
                    if e_lo > worst_est {
                        worst_est = e_lo;
                    }
                    if e_hi > worst_est {
                        worst_est = e_hi;
                    }
                }
                if worst_est <= tol || cur_m == m_cap || bj < 1e-13 {
                    final_m = cur_m;
                    final_evals = d;
                    final_z = z;
                    break;
                }
            }
        }

        beta.push(bj);
        if bj < 1e-13 || cur_m == m_cap {
            if final_m == 0 {
                let mut d = alpha.clone();
                let mut z = vec![0.0; cur_m * cur_m];
                let e_sub = if cur_m > 1 { &beta[0..(cur_m - 1)] } else { &[] };
                if !tridiagonal_ql(&mut d, e_sub, &mut z) {
                    return None;
                }
                final_m = cur_m;
                final_evals = d;
                final_z = z;
            }
            break;
        }

        let mut q_next = vec![0.0; n];
        let inv_b = 1.0 / bj;
        for i in 0..n {
            q_next[i] = w[i] * inv_b;
        }
        q_basis.push(q_next);
    }

    if final_m < 2 * k_each {
        return None;
    }

    // Lift extremal Ritz vectors and verify actual sparse residual ||A*x - theta*x||_2 / ||A||_F
    let mut smallest = Vec::with_capacity(k_each);
    let mut largest = Vec::with_capacity(k_each);
    let mut max_residual = 0.0;

    for idx in 0..k_each {
        let cols = [idx, final_m - 1 - idx];
        for (slot, &col) in cols.iter().enumerate() {
            let theta = final_evals[col];
            for r in 0..n {
                ritz_y[r] = 0.0;
            }
            for row in 0..final_m {
                let coeff = final_z[row * final_m + col];
                let qrow = &q_basis[row];
                for r in 0..n {
                    ritz_y[r] += coeff * qrow[r];
                }
            }
            let yn = norm2(&ritz_y);
            if yn > 0.0 {
                for r in 0..n {
                    ritz_y[r] /= yn;
                }
            }
            a.spmv(&ritz_y, &mut w);
            let mut res2 = 0.0;
            for r in 0..n {
                let diff = w[r] - theta * ritz_y[r];
                res2 += diff * diff;
            }
            let rel = sqrt(res2) / norm_a;
            if rel > max_residual {
                max_residual = rel;
            }
            if slot == 0 {
                smallest.push(theta);
            } else {
                largest.push(theta);
            }
        }
    }

    Some(LanczosResult {
        steps: final_m,
        reorth_events,
        smallest,
        largest,
        max_residual,
    })
}
