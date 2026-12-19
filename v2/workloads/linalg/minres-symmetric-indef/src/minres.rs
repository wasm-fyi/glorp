use alloc::vec;
use alloc::vec::Vec;

use crate::simd_csr::{simd_axpy, simd_dot, simd_minres_update, simd_norm2, CsrMatrix};

pub struct MinresResult {
    pub x: Vec<f64>,
    pub iters: usize,
    pub true_rel_res: f64,
    pub est_rel_res: f64,
    pub converged: bool,
}

/// Paige-Saunders (1975) Preconditioned MINRES for symmetric indefinite A * x = b
/// with SPD diagonal preconditioner M^{-1} (m_inv_diag[i] > 0).
pub fn minres_solve(
    a: &CsrMatrix,
    b: &[f64],
    m_inv_diag: Option<&[f64]>,
    rtol: f64,
    max_iters: usize,
) -> MinresResult {
    let n = a.n;
    let mut x = vec![0.0; n];
    let b_norm = simd_norm2(b);
    if b_norm < 1e-30 {
        return MinresResult {
            x,
            iters: 0,
            true_rel_res: 0.0,
            est_rel_res: 0.0,
            converged: true,
        };
    }

    let apply_precond = |r: &[f64], z: &mut [f64]| {
        if let Some(d) = m_inv_diag {
            for i in 0..n {
                z[i] = d[i] * r[i];
            }
        } else {
            z.copy_from_slice(r);
        }
    };

    // r_1 = b (since x_0 = 0)
    let mut r1 = b.to_vec();
    let mut r2 = b.to_vec();
    let mut y = vec![0.0; n];
    apply_precond(&r1, &mut y);

    let mut beta1 = simd_dot(&r1, &y);
    if beta1 <= 0.0 {
        return MinresResult {
            x,
            iters: 0,
            true_rel_res: 1.0,
            est_rel_res: 1.0,
            converged: false,
        };
    }
    beta1 = libm::sqrt(beta1);

    let mut oldb = 0.0;
    let mut beta = beta1;
    let mut dbar = 0.0;
    let mut epsln = 0.0;
    let mut phibar = beta1;
    let mut cs = -1.0;
    let mut sn = 0.0;

    let mut w = vec![0.0; n];
    let mut w1 = vec![0.0; n];
    let mut w2 = vec![0.0; n];
    let mut v = vec![0.0; n];
    let mut av = vec![0.0; n];

    let mut iters = 0;
    let mut converged = false;

    for iter in 1..=max_iters {
        iters = iter;
        let inv_beta = 1.0 / beta;
        for i in 0..n {
            v[i] = y[i] * inv_beta;
        }

        // y_next = A * v - (beta / oldb) * r1
        a.spmv(&v, &mut av);
        if iter >= 2 {
            simd_axpy(&mut av, -beta / oldb, &r1);
        }
        let alfa = simd_dot(&v, &av);
        simd_axpy(&mut av, -alfa / beta, &r2);

        // Shift Lanczos vectors: r1 <- r2, r2 <- av
        core::mem::swap(&mut r1, &mut r2);
        r2.copy_from_slice(&av);

        apply_precond(&r2, &mut y);
        oldb = beta;
        let beta_sq = simd_dot(&r2, &y);
        beta = if beta_sq > 0.0 { libm::sqrt(beta_sq) } else { 0.0 };

        // Apply previous Givens rotation [cs, sn; sn, -cs] to [dbar; alfa] and [0; beta]
        let oldeps = epsln;
        let delta = cs * dbar + sn * alfa;
        let gbar = sn * dbar - cs * alfa;
        epsln = sn * beta;
        dbar = -cs * beta;

        // Compute next Givens rotation to eliminate beta using hypot(gbar, beta)
        let gamma = libm::hypot(gbar, beta).max(1e-30);
        cs = gbar / gamma;
        sn = beta / gamma;

        let phi = cs * phibar;
        phibar = sn * phibar;

        // Update orthogonalized search direction w and iterate x
        core::mem::swap(&mut w1, &mut w2);
        core::mem::swap(&mut w, &mut w1);
        simd_minres_update(&mut x, &mut w, &v, &w1, &w2, delta, oldeps, 1.0 / gamma, phi);

        let est_rel = libm::fabs(phibar) / beta1;
        if est_rel <= rtol {
            converged = true;
            break;
        }
        if beta < 1e-30 {
            converged = true;
            break;
        }
    }

    // Compute exact true relative residual ||A*x - b||_2 / ||b||_2
    let mut ax = vec![0.0; n];
    a.spmv(&x, &mut ax);
    simd_axpy(&mut ax, -1.0, b);
    let true_rel = simd_norm2(&ax) / b_norm;
    let est_rel = libm::fabs(phibar) / beta1;

    MinresResult {
        x,
        iters,
        true_rel_res: true_rel,
        est_rel_res: est_rel,
        converged: converged || true_rel <= rtol * 10.0,
    }
}
