#![no_std]

extern crate alloc;

mod alloc_bump;
mod dfa;
mod instances;
mod layered_graph;
mod regex;
mod solver;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::instances::build_suite;
use crate::solver::{solve_csp, verify_solution};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn brute_force_count(prob: &solver::CspProblem) -> u64 {
    let mut seq = [0u8; 8];
    let total = 1usize << (2 * prob.seq_len);
    let mut count = 0u64;
    for mask in 0..total {
        for i in 0..prob.seq_len {
            seq[i] = ((mask >> (2 * i)) & 3) as u8;
        }
        if verify_solution(prob, &seq[..prob.seq_len]) {
            count += 1;
        }
    }
    count
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let suite = build_suite();
    let mut digest: Vec<u8> = Vec::with_capacity(suite.len() * 80);

    for (idx, prob) in suite.iter().enumerate() {
        let stats = solve_csp(prob);
        if stats.solutions_found == 0 || !verify_solution(prob, &stats.best_solution) {
            trap();
        }

        // Cross-check instance 0 against exhaustive brute-force count
        if idx == 0 {
            let exact = brute_force_count(prob);
            if stats.solutions_found != exact {
                trap();
            }
        }

        let mut dfa_states = 0u64;
        for d in &prob.dfas {
            dfa_states += d.num_states as u64;
        }

        let fields = [
            dfa_states,
            stats.solutions_found,
            stats.best_cost,
            stats.nodes,
            stats.backtracks,
            stats.arc_prunings,
            stats.gcc_prunings,
        ];
        for f in fields {
            digest.extend_from_slice(&f.to_le_bytes());
        }
        digest.extend_from_slice(&stats.best_solution);
        digest.extend_from_slice(&stats.first_solution);
    }

    xxh3_64(&digest)
}
