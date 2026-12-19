#![no_std]

extern crate alloc;

mod alloc_bump;
mod corpus;
mod mcf;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::corpus::{build_grid_backbone, build_layered_wan};
use crate::mcf::solve_garg_konemann;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn run_suite() -> u64 {
    let mut digest_buf = Vec::<u8>::with_capacity(4096);

    let cases: [(u8, usize, usize, usize, u32); 4] = [
        (0, 4, 5, 6, 4), // 20-node grid torus, 6 commodities, eps = 0.25
        (1, 4, 6, 6, 4), // 24-node layered WAN, 6 commodities, eps = 0.25
        (0, 5, 6, 8, 5), // 30-node grid torus, 8 commodities, eps = 0.20
        (1, 5, 6, 8, 4), // 30-node layered WAN, 8 commodities, eps = 0.25
    ];

    for (idx, &(kind, a, b, k_count, inv_eps)) in cases.iter().enumerate() {
        let seed = 0x4D43_4646_5054_4153u64 ^ ((idx as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let mut prob = if kind == 0 {
            build_grid_backbone(a, b, k_count, seed)
        } else {
            build_layered_wan(a, b, k_count, seed)
        };

        let sol = solve_garg_konemann(&mut prob, inv_eps);
        if !sol.verified {
            return 0xDEAD_ACF0_0000_0000 | (idx as u64);
        }

        // Check empirical (1+eps)-approximation quality against dual bound
        let eps = 1.0 / (inv_eps as f64);
        let gap_ratio = sol.dual_upper / sol.primal_lambda;
        if gap_ratio > (1.0 + eps) * (1.0 + eps) + 0.15 {
            return 0xDEAD_ACF1_0000_0000 | (idx as u64);
        }

        let q_lambda = (sol.primal_lambda * 1_000_000.0) as u64;
        let q_dual = (sol.dual_upper * 1_000_000.0) as u64;
        let q_cong = (sol.max_congestion * 1_000_000.0) as u64;
        let q_flow = (sol.total_scaled_flow * 1_000.0) as u64;

        digest_buf.extend_from_slice(&q_lambda.to_le_bytes());
        digest_buf.extend_from_slice(&q_dual.to_le_bytes());
        digest_buf.extend_from_slice(&q_cong.to_le_bytes());
        digest_buf.extend_from_slice(&q_flow.to_le_bytes());
        digest_buf.extend_from_slice(&sol.phases.to_le_bytes());
        digest_buf.extend_from_slice(&sol.dijkstra_calls.to_le_bytes());
        for &load in &sol.edge_loads {
            let ql = (load * 100_000.0) as u32;
            digest_buf.extend_from_slice(&ql.to_le_bytes());
        }
    }

    xxh3_64(&digest_buf)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    run_suite()
}
