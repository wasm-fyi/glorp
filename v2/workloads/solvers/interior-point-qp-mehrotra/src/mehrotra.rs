use crate::kkt::{simd_dot, KktLdlt};
use nalgebra::{DMatrix, DVector};

/// Convex Quadratic Program in standard primal-dual form:
///   min  0.5 * x^T P x + q^T x
///   s.t. A x = b
///        G x + s = h,  s >= 0
pub struct ConvexQp {
    pub n: usize,
    pub m_eq: usize,
    pub m_ineq: usize,
    pub p: DMatrix<f64>,
    pub q: DVector<f64>,
    pub a: DMatrix<f64>,
    pub b: DVector<f64>,
    pub g: DMatrix<f64>,
    pub h: DVector<f64>,
}

pub struct QpSolution {
    pub x: Vec<f64>,
    pub y: Vec<f64>,
    pub s: Vec<f64>,
    pub z: Vec<f64>,
    pub obj_val: f64,
    pub primal_res: f64,
    pub dual_res: f64,
    pub gap: f64,
    pub iters: usize,
    pub converged: bool,
}

fn inf_norm(v: &[f64]) -> f64 {
    let mut m = 0.0f64;
    for &x in v {
        let ax = libm::fabs(x);
        if ax > m {
            m = ax;
        }
    }
    m
}

/// Fraction-to-the-boundary maximum step size alpha in (0, 1] such that v + alpha * dv >= 0.
fn max_step(v: &[f64], dv: &[f64]) -> f64 {
    let mut alpha = 1.0f64;
    for i in 0..v.len() {
        if dv[i] < -1e-16 {
            let ratio = -v[i] / dv[i];
            if ratio < alpha {
                alpha = ratio;
            }
        }
    }
    if alpha < 0.0 {
        0.0
    } else {
        alpha
    }
}

/// Solve Convex QP using Mehrotra's Predictor-Corrector Primal-Dual Interior-Point Method.
pub fn solve_mehrotra_qp(qp: &ConvexQp, max_iters: usize, tol: f64) -> QpSolution {
    let n = qp.n;
    let m_eq = qp.m_eq;
    let m_ineq = qp.m_ineq;
    let dim = n + m_eq + m_ineq;

    // Flatten row-major matrices P, A, G for fast SIMD128 KKT assembly
    let mut p_flat = vec![0.0f64; n * n];
    for r in 0..n {
        for c in 0..n {
            p_flat[r * n + c] = 0.5 * (qp.p[(r, c)] + qp.p[(c, r)]);
        }
    }
    let mut a_flat = vec![0.0f64; m_eq * n];
    for r in 0..m_eq {
        for c in 0..n {
            a_flat[r * n + c] = qp.a[(r, c)];
        }
    }
    let mut g_flat = vec![0.0f64; m_ineq * n];
    for r in 0..m_ineq {
        for c in 0..n {
            g_flat[r * n + c] = qp.g[(r, c)];
        }
    }

    let mut x = vec![0.0f64; n];
    let mut y = vec![0.0f64; m_eq];
    let mut s = vec![1.0f64; m_ineq];
    let mut z = vec![1.0f64; m_ineq];
    let mut w_diag = vec![1.0f64; m_ineq];

    let mut kkt = KktLdlt::new(n, m_eq, m_ineq);
    let mut rhs = vec![0.0f64; dim];
    let mut sol = vec![0.0f64; dim];

    // 1. Initial point via regularized KKT solve with W = I
    kkt.assemble_and_factor(&p_flat, &a_flat, &g_flat, &w_diag, n, m_eq, m_ineq, 1e-8);
    for i in 0..n {
        rhs[i] = -qp.q[i];
    }
    for i in 0..m_eq {
        rhs[n + i] = qp.b[i];
    }
    for i in 0..m_ineq {
        rhs[n + m_eq + i] = qp.h[i];
    }
    kkt.solve_refined(&rhs, &mut sol);

    x.copy_from_slice(&sol[..n]);
    y.copy_from_slice(&sol[n..n + m_eq]);
    let z0 = &sol[n + m_eq..];

    // Shift s = -z0 and z = z0 strictly positive with balanced centering
    if m_ineq > 0 {
        let mut s_raw = vec![0.0f64; m_ineq];
        for i in 0..m_ineq {
            s_raw[i] = -z0[i];
        }
        let min_s = s_raw.iter().copied().fold(f64::INFINITY, f64::min);
        let shift_s = if min_s < 1e-2 { 1.0 - min_s } else { 0.0 };
        for i in 0..m_ineq {
            s[i] = (s_raw[i] + shift_s).max(1.0);
        }
        let min_z = z0.iter().copied().fold(f64::INFINITY, f64::min);
        let shift_z = if min_z < 1e-2 { 1.0 - min_z } else { 0.0 };
        for i in 0..m_ineq {
            z[i] = (z0[i] + shift_z).max(1.0);
        }
    }

    let mut r_d = vec![0.0f64; n];
    let mut r_eq = vec![0.0f64; m_eq];
    let mut r_in = vec![0.0f64; m_ineq];
    let mut ds_aff = vec![0.0f64; m_ineq];
    let mut dz_aff = vec![0.0f64; m_ineq];
    let mut ds = vec![0.0f64; m_ineq];

    let mut iters = 0usize;
    let mut converged = false;
    let mut final_p_res = 0.0f64;
    let mut final_d_res = 0.0f64;
    let mut final_gap = 0.0f64;

    let rhs_scale = 1.0
        + inf_norm(qp.q.as_slice())
            .max(inf_norm(qp.b.as_slice()))
            .max(inf_norm(qp.h.as_slice()));

    for iter in 0..max_iters {
        iters = iter;

        // Compute residuals:
        // r_d  = P x + q + A^T y + G^T z
        // r_eq = A x - b
        // r_in = G x + s - h
        for i in 0..n {
            let mut v = simd_dot(&p_flat[i * n..(i + 1) * n], &x) + qp.q[i];
            for r in 0..m_eq {
                v += a_flat[r * n + i] * y[r];
            }
            for r in 0..m_ineq {
                v += g_flat[r * n + i] * z[r];
            }
            r_d[i] = v;
        }
        for r in 0..m_eq {
            r_eq[r] = simd_dot(&a_flat[r * n..(r + 1) * n], &x) - qp.b[r];
        }
        for r in 0..m_ineq {
            r_in[r] = simd_dot(&g_flat[r * n..(r + 1) * n], &x) + s[r] - qp.h[r];
        }

        let mu = if m_ineq > 0 {
            simd_dot(&s, &z) / (m_ineq as f64)
        } else {
            0.0
        };
        final_p_res = inf_norm(&r_eq).max(inf_norm(&r_in));
        final_d_res = inf_norm(&r_d);
        final_gap = mu;

        if final_p_res <= tol * rhs_scale && final_d_res <= tol * rhs_scale && final_gap <= tol {
            converged = true;
            break;
        }

        for i in 0..m_ineq {
            // Clamp ratio to prevent extreme ill-conditioning near convergence
            w_diag[i] = (s[i] / z[i]).clamp(1e-12, 1e12);
        }

        let static_reg = (1e-9 * (1.0 + mu)).min(1e-7);
        kkt.assemble_and_factor(&p_flat, &a_flat, &g_flat, &w_diag, n, m_eq, m_ineq, static_reg);

        // 2. Affine predictor step:
        // [P  A^T  G^T] [dx] = [-r_d]
        // [A   0    0 ] [dy] = [-r_eq]
        // [G   0   -W ] [dz] = [-r_in + s]  (since dz * w + ds = -s*z/z = -s => -r_in - (-s) = -r_in + s)
        for i in 0..n {
            rhs[i] = -r_d[i];
        }
        for i in 0..m_eq {
            rhs[n + i] = -r_eq[i];
        }
        for i in 0..m_ineq {
            rhs[n + m_eq + i] = -r_in[i] + s[i];
        }
        kkt.solve_refined(&rhs, &mut sol);

        if m_ineq == 0 {
            for i in 0..n {
                x[i] += sol[i];
            }
            for i in 0..m_eq {
                y[i] += sol[n + i];
            }
            continue;
        }

        dz_aff.copy_from_slice(&sol[n + m_eq..]);
        for i in 0..m_ineq {
            ds_aff[i] = -s[i] - w_diag[i] * dz_aff[i];
        }

        let alpha_p_aff = max_step(&s, &ds_aff);
        let alpha_d_aff = max_step(&z, &dz_aff);

        let mut mu_aff = 0.0f64;
        for i in 0..m_ineq {
            let si = s[i] + alpha_p_aff * ds_aff[i];
            let zi = z[i] + alpha_d_aff * dz_aff[i];
            mu_aff += si * zi;
        }
        mu_aff /= m_ineq as f64;
        let ratio = (mu_aff / mu.max(1e-18)).clamp(0.0, 1.0);
        let sigma = (ratio * ratio * ratio).clamp(1e-5, 1.0);

        // 3. Corrector + Centering step reusing factored L D L^T:
        // s_i * dz_i + z_i * ds_i = -(s_i * z_i + ds_aff_i * dz_aff_i - sigma * mu)
        // Dividing by z_i: w_i * dz_i + ds_i = -s_i - (ds_aff_i * dz_aff_i - sigma * mu) / z_i
        for i in 0..n {
            rhs[i] = -r_d[i];
        }
        for i in 0..m_eq {
            rhs[n + i] = -r_eq[i];
        }
        for i in 0..m_ineq {
            let corr_term = (ds_aff[i] * dz_aff[i] - sigma * mu) / z[i];
            rhs[n + m_eq + i] = -r_in[i] + s[i] + corr_term;
        }
        kkt.solve_refined(&rhs, &mut sol);

        let dx = &sol[..n];
        let dy = &sol[n..n + m_eq];
        let dz = &sol[n + m_eq..];
        for i in 0..m_ineq {
            let corr_term = (ds_aff[i] * dz_aff[i] - sigma * mu) / z[i];
            ds[i] = -s[i] - corr_term - w_diag[i] * dz[i];
        }

        let alpha_p = (0.99 * max_step(&s, &ds)).min(1.0);
        let alpha_d = (0.99 * max_step(&z, &dz)).min(1.0);

        for i in 0..n {
            x[i] += alpha_p * dx[i];
        }
        for i in 0..m_eq {
            y[i] += alpha_d * dy[i];
        }
        for i in 0..m_ineq {
            s[i] = (s[i] + alpha_p * ds[i]).max(1e-14);
            z[i] = (z[i] + alpha_d * dz[i]).max(1e-14);
        }
    }

    // Evaluate objective 0.5 * x^T P x + q^T x
    let mut quad = 0.0f64;
    for i in 0..n {
        quad += x[i] * simd_dot(&p_flat[i * n..(i + 1) * n], &x);
    }
    let lin = simd_dot(qp.q.as_slice(), &x);
    let obj_val = 0.5 * quad + lin;

    QpSolution {
        x,
        y,
        s,
        z,
        obj_val,
        primal_res: final_p_res,
        dual_res: final_d_res,
        gap: final_gap,
        iters,
        converged,
    }
}
