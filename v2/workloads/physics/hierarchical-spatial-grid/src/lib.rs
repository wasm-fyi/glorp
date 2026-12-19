mod bodies;
mod hgrid;
mod sim;

use bodies::generate_multiscale_bodies;
use hgrid::HierarchicalGrid;
use sim::{step_multiscale_sim, verify_against_bruteforce};

const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(FNV_PRIME)
}

#[inline]
fn hash_f32(h: u64, x: f32, scale: f32) -> u64 {
    if !x.is_finite() {
        return fnv1a64(h, 0xDEADBEEF);
    }
    let q = (x * scale).clamp(-2.0e9, 2.0e9) as i32;
    fnv1a64(h, q as u32 as u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut bodies = generate_multiscale_bodies();
    let mut grid = HierarchicalGrid::new();

    // 1. Self-check: 4-level HGrid must match O(N^2) brute-force broadphase with 0 misses & 0 dups
    let err = verify_against_bruteforce(&mut grid, &bodies);
    if err != 0 {
        return err;
    }

    let mut h = FNV_OFFSET;
    for l in 0..4 {
        h = fnv1a64(h, grid.level_counts[l] as u64);
    }

    // 2. Run 45 dynamic broadphase + impulse steps across all 4 size scales
    let mut pairs = Vec::with_capacity(512);
    let (total_pairs, total_impulses) = step_multiscale_sim(&mut grid, &mut bodies, &mut pairs, 45, 1.0 / 60.0);

    h = fnv1a64(h, total_pairs);
    h = fnv1a64(h, total_impulses);

    for (idx, b) in bodies.iter().enumerate() {
        h = fnv1a64(h, b.tier as u64);
        h = fnv1a64(h, grid.cell_x[idx] as i32 as u32 as u64);
        h = fnv1a64(h, grid.cell_y[idx] as i32 as u32 as u64);
        h = fnv1a64(h, grid.cell_z[idx] as i32 as u32 as u64);
        h = hash_f32(h, b.pos.x, 1000.0);
        h = hash_f32(h, b.pos.y, 1000.0);
        h = hash_f32(h, b.pos.z, 1000.0);
        h = hash_f32(h, b.vel.x, 100.0);
        h = hash_f32(h, b.vel.y, 100.0);
        h = hash_f32(h, b.vel.z, 100.0);
    }
    h
}
