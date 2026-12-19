mod cspace;
mod fmt_planner;

use cspace::build_cspace_scene;
use fmt_planner::solve_fmt_star;
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 14695981039346656037u64;
    for scen_id in 0..3 {
        let scene = build_cspace_scene(scen_id);
        let res = solve_fmt_star(&scene, 680, 0xF375_0001u64 + scen_id as u64);

        let mut buf: Vec<u64> = Vec::with_capacity(res.path.len() + 4);
        buf.push(res.path.len() as u64);
        buf.push((res.goal_cost * 10000.0) as u64);
        buf.push(res.collision_checks);
        buf.push(res.gc_digest);
        for &pid in &res.path {
            buf.push(pid as u64);
        }
        let bytes = unsafe {
            core::slice::from_raw_parts(buf.as_ptr() as *const u8, buf.len() * 8)
        };
        let h = xxh64(bytes, 0xF375_AA00 + scen_id as u64);
        acc ^= h.wrapping_mul(1099511628211);
        acc = acc.wrapping_mul(1099511628211);
    }
    acc
}
