#![no_std]

extern crate alloc;

mod alloc_bump;
mod instances;
mod lit;
mod rc2;
mod sat;
mod totalizer;
mod verify;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::instances::build_benchmark_suite;
use crate::rc2::Rc2Solver;
use crate::verify::verify_solution;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let suite = build_benchmark_suite();
    let mut digest_bytes: Vec<u8> = Vec::with_capacity(suite.len() * 64);

    for inst in &suite {
        let sol = Rc2Solver::solve_instance(inst);
        let model_tag = verify_solution(inst, &sol);

        // Fold optimal cost, model digest, and RC2 + SAT telemetry into xxHash3
        let fields = [
            sol.optimal_cost,
            model_tag,
            sol.stats.cores_found,
            sol.stats.total_core_lits,
            sol.stats.totalizers_created,
            sol.stats.bound_expansions,
            sol.stats.weight_splits,
            sol.stats.sat.conflicts,
        ];
        for f in fields {
            digest_bytes.extend_from_slice(&f.to_le_bytes());
        }
    }

    xxh3_64(&digest_bytes)
}
