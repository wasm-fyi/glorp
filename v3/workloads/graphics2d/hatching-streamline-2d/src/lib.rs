mod integrator;
mod spatial_grid;
mod tensor_field;

use core::arch::wasm32::*;
use xxhash_rust::xxh64::xxh64;

use crate::integrator::{generate_jobard_lefer_hatching, Streamline};
use crate::tensor_field::TensorField;

fn hash_streamlines(lines: &[Streamline], mut seed: u64) -> u64 {
    let mut buf = Vec::with_capacity(128);
    let mut total_pts = 0u64;
    let mut total_len = 0.0f32;

    for sl in lines {
        total_pts += sl.pts.len() as u64;
        buf.clear();
        for i in 0..sl.pts.len() {
            let p = sl.pts[i];
            if i > 0 {
                total_len += p.distance(sl.pts[i - 1]);
            }
            let v = f32x4(p.x, p.y, 16.0, 0.5);
            let scaled = f32x4_relaxed_madd(v, f32x4(16.0, 16.0, 0.0, 0.0), f32x4_splat(0.5));
            let q = i32x4_relaxed_trunc_f32x4(scaled);
            let qx = i32x4_extract_lane::<0>(q);
            let qy = i32x4_extract_lane::<1>(q);
            buf.extend_from_slice(&qx.to_le_bytes());
            buf.extend_from_slice(&qy.to_le_bytes());
        }
        buf.push(if sl.minor { 1 } else { 0 });
        seed = xxh64(&buf, seed);
    }

    let q_len = (total_len * 32.0) as u64;
    seed = xxh64(&total_pts.to_le_bytes(), seed);
    seed = xxh64(&q_len.to_le_bytes(), seed);
    seed
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let field = TensorField::build_analytic();

    // Primary curvature-aligned hatching streamlines
    let primary = generate_jobard_lefer_hatching(&field, 4.2, 2.3, false, 0.0);
    // Secondary orthogonal cross-hatch streamlines in denser shaded regions
    let cross_hatch = generate_jobard_lefer_hatching(&field, 5.4, 3.0, true, 0.42);

    let h1 = hash_streamlines(&primary, 14695981039346656037);
    let h2 = hash_streamlines(&cross_hatch, h1);
    let counts = ((primary.len() as u64) << 32) | (cross_hatch.len() as u64);
    xxh64(&counts.to_le_bytes(), h2)
}
