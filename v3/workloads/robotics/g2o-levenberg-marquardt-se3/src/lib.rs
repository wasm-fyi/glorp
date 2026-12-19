mod graph;
mod se3;
mod simd_ops;
mod solver;

use xxhash_rust::xxh64::xxh64;

use crate::graph::build_ba_slam_graph;
use crate::solver::{schur64_reset_stats, schur64_trace_digest, solve_lm_schur};

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        schur64_reset_stats();
    }

    let mut digest: u64 = 14695981039346656037;

    for scenario in 0..2 {
        let mut g = build_ba_slam_graph(scenario);
        let stats = solve_lm_schur(&mut g, 14);

        let mut payload: Vec<u8> = Vec::with_capacity(4096);
        let q_init = (stats.initial_chi2 * 100.0).round() as i64;
        let q_final = (stats.final_chi2 * 100.0).round() as i64;
        payload.extend_from_slice(&q_init.to_le_bytes());
        payload.extend_from_slice(&q_final.to_le_bytes());
        payload.extend_from_slice(&stats.accepted_steps.to_le_bytes());
        payload.extend_from_slice(&stats.rejected_steps.to_le_bytes());

        for p in &g.poses {
            let xi = p.log();
            for k in 0..6 {
                let q = (xi[k] * 10000.0).round() as i64;
                payload.extend_from_slice(&q.to_le_bytes());
            }
        }

        for lm in &g.landmarks {
            for k in 0..3 {
                let q = (lm[k] * 10000.0).round() as i64;
                payload.extend_from_slice(&q.to_le_bytes());
            }
        }

        let h_graph = xxh64(&payload, 0x6205E300u64 + scenario as u64);
        let h_mem64 = unsafe { schur64_trace_digest() };

        digest = (digest ^ h_graph).wrapping_mul(1099511628211);
        digest = (digest ^ h_mem64).wrapping_mul(1099511628211);
    }

    digest
}
