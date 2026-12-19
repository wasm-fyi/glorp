//! interior-point-mehrotra: Mehrotra Predictor-Corrector Primal-Dual Interior-Point LP Solver
//! with AMD-ordered Sparse Cholesky Normal Equations and Gondzio Centrality Correctors.

mod amd;
mod cholesky;
mod instances;
mod mehrotra;
mod simd;
mod sparse;

use xxhash_rust::xxh64::xxh64;

use crate::instances::{
    gen_l1_regression_lp, gen_mesh_network_flow_lp, gen_production_planning_lp,
    gen_transportation_lp,
};
use crate::mehrotra::{solve_lp_mehrotra, LpProblem};

/// Tail-recursive suite driver so LLVM with `+tail-call` emits Wasm 3.0 `return_call`.
#[inline(never)]
fn run_suite_stage(stage: u32, acc: u64) -> u64 {
    let lp: LpProblem = match stage {
        0 => gen_production_planning_lp(10, 6, 5, 0x1E04_0001_A55A_1111),
        1 => gen_transportation_lp(10, 12, 0x1E04_0002_B66B_2222),
        2 => gen_l1_regression_lp(72, 48, 0x1E04_0003_C77C_3333),
        3 => gen_mesh_network_flow_lp(6, 7, 0x1E04_0004_D88D_4444),
        _ => return acc,
    };

    let sol = solve_lp_mehrotra(&lp, 60, 1e-7);

    // Strictly enforce KKT convergence & optimality on every LP instance!
    if !sol.converged || sol.primal_res > 1e-6 || sol.dual_res > 1e-6 || sol.rel_gap > 1e-6 {
        core::arch::wasm32::unreachable();
    }

    // Quantize converged primal & dual objectives to 1e-4 precision for cross-engine determinism
    let q_pobj = (sol.primal_obj * 1e4).round() as i64;
    let q_dobj = (sol.dual_obj * 1e4).round() as i64;

    // Also verify primal/dual objective agreement to 1e-3
    if (q_pobj - q_dobj).abs() > 10 {
        core::arch::wasm32::unreachable();
    }

    // Verify complementary slackness x^T s / n is near zero and dual solution is finite
    let comp_gap: f64 = sol.x.iter().zip(sol.s.iter()).map(|(xi, si)| xi * si).sum::<f64>()
        / (sol.x.len() as f64);
    let y_l1: f64 = sol.y.iter().map(|yi| yi.abs()).sum();
    if comp_gap > 1e-5 || !y_l1.is_finite() {
        core::arch::wasm32::unreachable();
    }

    // Quantize primal solution vector norm and selected basis sum
    let mut x_sum_q: i64 = (y_l1 * 1e2).round() as i64;
    for (j, &xj) in sol.x.iter().enumerate() {
        let q = (xj * 1e3).round() as i64;
        x_sum_q = x_sum_q.wrapping_add(q.wrapping_mul((j as i64) + 1));
    }

    let payload = [
        stage as u64,
        q_pobj as u64,
        q_dobj as u64,
        x_sum_q as u64,
        sol.chol_nnz as u64,
        sol.iterations as u64,
        sol.gondzio_accepted as u64,
    ];
    let mut bytes = [0u8; 56];
    for (k, &w) in payload.iter().enumerate() {
        bytes[k * 8..(k + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    let h = xxh64(&bytes, acc ^ 0x9E37_79B9_7F4A_7C15);

    run_suite_stage(stage + 1, h)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    run_suite_stage(0, 0xCBF2_9CE4_8422_2325)
}
