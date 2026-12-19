mod kkt;
mod mehrotra;
mod problems;

use mehrotra::solve_mehrotra_qp;
use problems::{build_mpc_qp, build_portfolio_qp, step_plant};
use xxhash_rust::xxh3::xxh3_64;

fn push_quantized(buf: &mut Vec<u8>, vals: &[f64], scale: f64) {
    for &v in vals {
        let q = libm::round(v * scale) as i64;
        buf.extend_from_slice(&q.to_le_bytes());
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut buf = Vec::with_capacity(2048);

    // 1. Markowitz Efficient Frontier: 5 risk-aversion sweeps (n=28, m_eq=2, m_ineq=57)
    let lambdas = [0.5, 1.5, 3.0, 6.0, 12.0];
    let mut prev_risk = f64::INFINITY;
    for (idx, &lam) in lambdas.iter().enumerate() {
        let qp = build_portfolio_qp(0x9E37_79B9_7F4A_7C15, lam);
        let sol = solve_mehrotra_qp(&qp, 45, 1e-7);
        if !sol.converged || sol.primal_res > 1e-5 || sol.dual_res > 1e-5 || sol.gap > 1e-5 {
            return 0xDEAD0001 | (idx as u64);
        }
        if sol.s.iter().any(|&v| v < 0.0) || sol.z.iter().any(|&v| v < 0.0) {
            return 0xDEAD0008 | (idx as u64);
        }
        // Compute portfolio variance w^T Sigma w = (w^T P w) / lam; higher risk aversion must not increase variance
        let mut var = 0.0f64;
        for i in 0..qp.n {
            for j in 0..qp.n {
                var += sol.x[i] * (qp.p[(i, j)] / lam) * sol.x[j];
            }
        }
        if var > prev_risk + 1e-5 {
            return 0xDEAD0010 | (idx as u64);
        }
        prev_risk = var;

        buf.extend_from_slice(&(sol.iters as u32).to_le_bytes());
        push_quantized(&mut buf, &[sol.obj_val, var], 1_000_000.0);
        push_quantized(&mut buf, &sol.x, 1_000_000.0);
        push_quantized(&mut buf, &sol.y, 1_000_000.0);
    }

    // 2. Closed-loop receding-horizon MPC trajectory tracking over 6 steps
    let mut state = [-0.95, 0.35];
    let target_pos = 1.15;
    for step in 0..6usize {
        let qp = build_mpc_qp(state, target_pos);
        let sol = solve_mehrotra_qp(&qp, 45, 1e-7);
        if !sol.converged || sol.primal_res > 1e-5 || sol.dual_res > 1e-5 || sol.gap > 1e-5 {
            return 0xDEAD0020 | (step as u64);
        }
        // First control input u_0 is at index 2 * 8 = 16
        let u0 = sol.x[16];
        if libm::fabs(u0) > 1.2 + 1e-4 {
            return 0xDEAD0030 | (step as u64);
        }
        state = step_plant(state, u0);
        buf.extend_from_slice(&(sol.iters as u32).to_le_bytes());
        push_quantized(&mut buf, &[sol.obj_val, u0, state[0], state[1]], 1_000_000.0);
        push_quantized(&mut buf, &sol.x, 100_000.0);
    }

    xxh3_64(&buf)
}
