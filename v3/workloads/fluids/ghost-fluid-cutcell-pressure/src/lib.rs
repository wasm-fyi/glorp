mod ghost_fluid;
mod levelset;
mod pcg_simd;

use ghost_fluid::{gfm64_cutface_stress_sum, GhostFluidSystem};
use levelset::{LevelSetGrid, CELLS};
use pcg_simd::solve_gfm_pcg;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant(v: f32, scale: f32) -> u32 {
    let s = (v * scale).clamp(-1.0e9, 1.0e9);
    (s as i32) as u32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut grid = LevelSetGrid::new();
    let mut gfm = GhostFluidSystem::new(0.065);
    let dt = 0.008f32;

    let mut total_stress = 0.0f64;
    let mut total_res = 0.0f32;
    let mut total_cut_faces = 0i64;

    for step in 0..14 {
        grid.advect_fields(dt);
        if (step & 1) == 1 {
            grid.reinitialize_fast_sweep(4);
        }
        grid.compute_curvature();
        gfm.assemble(&grid, dt);
        total_cut_faces += gfm.cut_faces;
        total_stress += unsafe { gfm64_cutface_stress_sum(gfm.cut_faces) };
        total_res += solve_gfm_pcg(&mut gfm, 36);
        gfm.project_velocities(&mut grid, dt);
    }

    let mut words: Vec<u32> = Vec::with_capacity(CELLS + 16);
    words.push(total_cut_faces as u32);
    words.push(quant(total_res, 10000.0));
    words.push(quant(total_stress as f32, 10.0));

    let mut i = 0;
    while i < CELLS {
        words.push(quant(grid.phi[i], 10000.0));
        words.push(quant(gfm.p[i], 10000.0));
        words.push(quant(grid.u[i], 10000.0));
        words.push(quant(grid.v[i], 10000.0));
        i += 3;
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(words.as_ptr() as *const u8, words.len() * 4)
    };
    xxh64(bytes, 0x9e37_79b9_7f4a_7c15)
}
