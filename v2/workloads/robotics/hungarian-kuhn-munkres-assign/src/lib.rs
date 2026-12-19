mod fleet;
mod hungarian;

use fleet::{build_cost_matrix, generate_fleet_wave};
use hungarian::solve_kuhn_munkres;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let n = 64usize;
    let mut cost = vec![0i64; n * n];
    let mut payload = Vec::with_capacity(12 * (n + 2) * 8);

    for wave in 0u64..12 {
        let (robots, tasks) = generate_fleet_wave(wave, n);
        build_cost_matrix(&robots, &tasks, &mut cost);
        let res = solve_kuhn_munkres(&cost, n);

        // Verify strong LP duality: primal objective == dual potential sum
        if res.total_cost != res.dual_sum {
            return 0xDEAD_BAAD_0000_0001 ^ wave;
        }

        payload.extend_from_slice(&res.total_cost.to_le_bytes());
        payload.extend_from_slice(&res.dual_sum.to_le_bytes());
        for &col in &res.assign_col_for_row {
            payload.extend_from_slice(&(col as u32).to_le_bytes());
        }
    }

    xxh3_64(&payload)
}
