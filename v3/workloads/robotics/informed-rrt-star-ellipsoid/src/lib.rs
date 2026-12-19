mod collision;
mod planner;
mod sampler;

use collision::{build_4d_bugtrap, build_6d_narrow_passage};
use planner::run_informed_rrt_star;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn q64(v: f64) -> u64 {
    if v.is_nan() {
        return 0xDEAD_BEEF;
    }
    (libm::floor(v * 1e5 + 0.5) as i64) as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let scene6 = build_6d_narrow_passage();
    let r6 = run_informed_rrt_star(&scene6, 650, 0.85, 3.6, 0.85, 0x525254_36440001);

    let scene4 = build_4d_bugtrap();
    let r4 = run_informed_rrt_star(&scene4, 550, 0.75, 3.0, 0.75, 0x525254_34440002);

    let words = [
        q64(r6.best_cost),
        q64(r6.c_min),
        r6.nodes_added as u64,
        r6.rewires as u64,
        r6.informed_samples as u64,
        r6.path_hash,
        q64(r4.best_cost),
        q64(r4.c_min),
        r4.nodes_added as u64,
        r4.rewires as u64,
        r4.informed_samples as u64,
        r4.path_hash,
    ];
    let mut bytes = [0u8; 96];
    for (i, w) in words.iter().enumerate() {
        bytes[i * 8..(i + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    xxh64(&bytes, 0x4952_5254_5354_4152)
}
