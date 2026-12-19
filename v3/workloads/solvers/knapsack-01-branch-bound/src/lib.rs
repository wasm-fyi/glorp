mod corpus;
mod solver;

use corpus::build_knapsack_corpus;
use solver::{exact_dp_verify, solve_knapsack_mt};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    let x = (h ^ v).wrapping_mul(1099511628211);
    x ^ (x >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let corpus = build_knapsack_corpus();
    let mut h: u64 = 14695981039346656037;

    for (idx, inst) in corpus.iter().enumerate() {
        let sol = solve_knapsack_mt(&inst.items, inst.capacity);

        // On small/medium instances, strictly cross-check B&B profit against exact DP!
        if inst.items.len() <= 40 {
            let dp_opt = exact_dp_verify(&inst.items, inst.capacity);
            if sol.best_profit != dp_opt {
                core::arch::wasm32::unreachable();
            }
        }
        if sol.best_profit > sol.martello_toth_u2 || sol.martello_toth_u2 > sol.dantzig_ub {
            core::arch::wasm32::unreachable();
        }

        let mut raw_ids = Vec::with_capacity(sol.chosen_ids.len() * 4);
        for &id in &sol.chosen_ids {
            raw_ids.extend_from_slice(&id.to_le_bytes());
        }
        let id_hash = xxh64(&raw_ids, idx as u64);

        h = mix64(h, idx as u64);
        h = mix64(h, xxh64(inst.kind.as_bytes(), 0));
        h = mix64(h, sol.best_profit as u64);
        h = mix64(h, sol.total_weight as u64);
        h = mix64(h, sol.martello_toth_u2 as u64);
        h = mix64(h, sol.core_dp_profit as u64);
        h = mix64(h, sol.nodes_explored);
        h = mix64(h, sol.pruned_by_u2);
        h = mix64(h, id_hash);
    }

    h
}
