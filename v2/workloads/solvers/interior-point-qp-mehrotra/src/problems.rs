use crate::mehrotra::ConvexQp;
use nalgebra::{DMatrix, DVector};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

fn rand_f64(rng: &mut ChaCha8Rng) -> f64 {
    let u = rng.next_u64() >> 11;
    (u as f64) * (1.0 / 9007199254740992.0)
}

/// Build a Markowitz Factor-Covariance Portfolio Optimization QP:
///   n = 28 assets, 5-factor covariance P = lambda * (F * Sigma_f * F^T + D_idio)
///   Equality: sum(w) = 1, plus 2 sector-neutrality / target-exposure equalities
///   Inequality: 0 <= w_i <= max_cap (0.16), plus beta exposure cap
pub fn build_portfolio_qp(seed: u64, risk_aversion: f64) -> ConvexQp {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let n = 28usize;
    let k_factors = 5usize;

    let mut f_load = DMatrix::<f64>::zeros(n, k_factors);
    for i in 0..n {
        for f in 0..k_factors {
            f_load[(i, f)] = (rand_f64(&mut rng) - 0.45) * 0.45;
        }
    }
    let mut sigma_f = DMatrix::<f64>::zeros(k_factors, k_factors);
    for f in 0..k_factors {
        sigma_f[(f, f)] = 0.04 + 0.03 * (f as f64);
    }
    let mut p = &f_load * &sigma_f * f_load.transpose();
    for i in 0..n {
        p[(i, i)] += 0.02 + 0.04 * rand_f64(&mut rng);
    }
    p *= risk_aversion;

    // Expected returns mu -> minimize 0.5 w^T P w - mu^T w
    let mut q = DVector::<f64>::zeros(n);
    for i in 0..n {
        let mu_i = 0.04 + 0.14 * rand_f64(&mut rng);
        q[i] = -mu_i;
    }

    // Equality constraints:
    // 0: sum(w) = 1.0
    // 1: Tech/Growth group sum (assets 0..7) = 0.30
    let m_eq = 2usize;
    let mut a = DMatrix::<f64>::zeros(m_eq, n);
    for i in 0..n {
        a[(0, i)] = 1.0;
    }
    for i in 0..7 {
        a[(1, i)] = 1.0;
    }
    let b = DVector::from_vec(vec![1.0, 0.30]);

    // Inequality constraints G x <= h:
    // 0..n:   -w_i <= 0        (long-only)
    // n..2n:   w_i <= 0.16     (concentration cap)
    // 2n:      sum_{i=7..14} w_i <= 0.35 (sector 2 cap)
    let m_ineq = 2 * n + 1;
    let mut g = DMatrix::<f64>::zeros(m_ineq, n);
    let mut h = DVector::<f64>::zeros(m_ineq);
    for i in 0..n {
        g[(i, i)] = -1.0;
        h[i] = 0.0;
        g[(n + i, i)] = 1.0;
        h[n + i] = 0.16;
    }
    for i in 7..14 {
        g[(2 * n, i)] = 1.0;
    }
    h[2 * n] = 0.35;

    ConvexQp {
        n,
        m_eq,
        m_ineq,
        p,
        q,
        a,
        b,
        g,
        h,
    }
}

/// Build a Constrained Linear-Quadratic MPC QP over horizon H = 8:
/// State x_t in R^2 (position, velocity), control u_t in R^1.
/// Decision vector z = [x_1, ..., x_H, u_0, ..., u_{H-1}] in R^{3*H} (n = 24).
/// Dynamics: x_{t+1} = A_d x_t + B_d u_t  =>  2*H equality constraints!
/// Box constraints: |u_t| <= u_max (1.2), |pos_t| <= pos_max (1.8)
pub fn build_mpc_qp(x0: [f64; 2], ref_pos: f64) -> ConvexQp {
    let horizon = 8usize;
    let nx = 2usize;
    let nu = 1usize;
    let n = horizon * (nx + nu); // 24

    // Discrete double-integrator + mild damping (dt = 0.25)
    let a_d = [[1.0, 0.25], [-0.08, 0.92]];
    let b_d = [0.03125, 0.25];

    let mut p = DMatrix::<f64>::zeros(n, n);
    let mut q = DVector::<f64>::zeros(n);

    for t in 0..horizon {
        let base_x = t * nx;
        let q_pos = if t == horizon - 1 { 14.0 } else { 4.5 };
        let q_vel = if t == horizon - 1 { 1.5 } else { 0.4 };
        p[(base_x, base_x)] = q_pos;
        p[(base_x + 1, base_x + 1)] = q_vel;
        q[base_x] = -q_pos * ref_pos;

        let u_idx = horizon * nx + t;
        p[(u_idx, u_idx)] = 0.25;
    }

    // Dynamics equality constraints: x_{t+1} - A_d x_t - B_d u_t = 0 (for t=0, A_d x_0 on RHS)
    let m_eq = horizon * nx;
    let mut a = DMatrix::<f64>::zeros(m_eq, n);
    let mut b = DVector::<f64>::zeros(m_eq);

    for t in 0..horizon {
        let row = t * nx;
        let cur_x = t * nx;
        let u_idx = horizon * nx + t;

        // + x_{t+1}
        a[(row + 0, cur_x + 0)] = 1.0;
        a[(row + 1, cur_x + 1)] = 1.0;
        // - B_d u_t
        a[(row + 0, u_idx)] = -b_d[0];
        a[(row + 1, u_idx)] = -b_d[1];

        if t == 0 {
            b[row + 0] = a_d[0][0] * x0[0] + a_d[0][1] * x0[1];
            b[row + 1] = a_d[1][0] * x0[0] + a_d[1][1] * x0[1];
        } else {
            let prev_x = (t - 1) * nx;
            a[(row + 0, prev_x + 0)] = -a_d[0][0];
            a[(row + 0, prev_x + 1)] = -a_d[0][1];
            a[(row + 1, prev_x + 0)] = -a_d[1][0];
            a[(row + 1, prev_x + 1)] = -a_d[1][1];
        }
    }

    // Inequalities: |u_t| <= 1.2 (2*H) and |pos_t| <= 1.8 (2*H)
    let m_ineq = 4 * horizon;
    let mut g = DMatrix::<f64>::zeros(m_ineq, n);
    let mut h = DVector::<f64>::zeros(m_ineq);
    for t in 0..horizon {
        let u_idx = horizon * nx + t;
        let r0 = 2 * t;
        g[(r0, u_idx)] = 1.0;
        h[r0] = 1.2;
        g[(r0 + 1, u_idx)] = -1.0;
        h[r0 + 1] = 1.2;

        let pos_idx = t * nx;
        let r1 = 2 * horizon + 2 * t;
        g[(r1, pos_idx)] = 1.0;
        h[r1] = 1.8;
        g[(r1 + 1, pos_idx)] = -1.0;
        h[r1 + 1] = 1.8;
    }

    ConvexQp {
        n,
        m_eq,
        m_ineq,
        p,
        q,
        a,
        b,
        g,
        h,
    }
}

pub fn step_plant(x: [f64; 2], u: f64) -> [f64; 2] {
    [
        1.0 * x[0] + 0.25 * x[1] + 0.03125 * u,
        -0.08 * x[0] + 0.92 * x[1] + 0.25 * u,
    ]
}
