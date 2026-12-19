mod env_sim;
mod planner;

use env_sim::build_scenario;
use planner::run_dstar_scenario;
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 14695981039346656037u64;
    for scen_id in 0..3 {
        let scen = build_scenario(scen_id);
        let (trace, expansions, gc_h) = run_dstar_scenario(scen);
        let bytes = unsafe {
            core::slice::from_raw_parts(trace.as_ptr() as *const u8, trace.len() * 4)
        };
        let th = xxh64(bytes, 0xD57A_0000 + scen_id as u64);
        acc ^= th.wrapping_mul(1099511628211);
        acc ^= expansions.wrapping_mul(0x9e3779b97f4a7c15);
        acc ^= gc_h.rotate_left(17);
        acc = acc.wrapping_mul(1099511628211);
    }
    acc
}
