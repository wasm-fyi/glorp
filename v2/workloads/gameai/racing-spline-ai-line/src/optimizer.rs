use core::arch::wasm32::*;
use glam::Vec2;
use crate::track::{Track, TRACK_N};

pub struct LineSolution {
    pub alpha: [f32; TRACK_N],
    pub points_x: [f32; TRACK_N],
    pub points_y: [f32; TRACK_N],
    pub ds: [f32; TRACK_N],
    pub curvature: [f32; TRACK_N],
    pub total_kappa2: f32,
}

/// Computes signed Menger curvature from three consecutive 2D points.
#[inline]
fn signed_curvature(p0: Vec2, p1: Vec2, p2: Vec2) -> f32 {
    let d1 = p1 - p0;
    let d2 = p2 - p1;
    let d3 = p2 - p0;
    let l1 = d1.length();
    let l2 = d2.length();
    let l3 = d3.length();
    let denom = (l1 * l2 * l3).max(1e-4);
    let cross = d1.x * d2.y - d1.y * d2.x;
    2.0 * cross / denom
}

/// Vectorized SIMD128 pass evaluating squared curvature cost over all stations.
#[inline]
fn simd_curvature_energy(kappa: &[f32; TRACK_N], ds: &[f32; TRACK_N]) -> f32 {
    let mut acc = f32x4_splat(0.0);
    let mut i = 0;
    while i < TRACK_N {
        unsafe {
            let vk = v128_load(kappa.as_ptr().add(i) as *const v128);
            let vd = v128_load(ds.as_ptr().add(i) as *const v128);
            let vk2 = f32x4_mul(vk, vk);
            acc = f32x4_add(acc, f32x4_mul(vk2, vd));
        }
        i += 4;
    }
    f32x4_extract_lane::<0>(acc)
        + f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc)
}

/// Optimizes lateral offsets `alpha[i] in [-w_right, w_left]` via iterative quadratic
/// curvature smoothing (projected Gauss-Seidel / SOR with damped line search).
pub fn optimize_minimum_curvature(track: &Track, vehicle_half_width: f32) -> LineSolution {
    let mut alpha = [0.0f32; TRACK_N];
    let mut px = [0.0f32; TRACK_N];
    let mut py = [0.0f32; TRACK_N];
    let mut ds = [1.0f32; TRACK_N];
    let mut curvature = [0.0f32; TRACK_N];

    for i in 0..TRACK_N {
        let p = track.samples[i].pos;
        px[i] = p.x;
        py[i] = p.y;
    }

    // 48 sweeps of projected SOR minimizing quadratic discrete bending energy
    // || (P_{i+1} - P_i)/ds_i - (P_i - P_{i-1})/ds_{i-1} ||^2 + tiny regularization
    let omega = 1.15f32;
    for sweep in 0..48 {
        let step_scale = if sweep < 16 { omega } else { 0.85 };
        for i in 0..TRACK_N {
            let im1 = (i + TRACK_N - 1) % TRACK_N;
            let ip1 = (i + 1) % TRACK_N;
            let im2 = (i + TRACK_N - 2) % TRACK_N;
            let ip2 = (i + 2) % TRACK_N;

            let p_im2 = Vec2::new(px[im2], py[im2]);
            let p_im1 = Vec2::new(px[im1], py[im1]);
            let p_ip1 = Vec2::new(px[ip1], py[ip1]);
            let p_ip2 = Vec2::new(px[ip2], py[ip2]);

            // Biharmonic cubic-spline minimum-curvature target point:
            // P_target = (4*(P_{i-1}+P_{i+1}) - (P_{i-2}+P_{i+2})) / 6
            let target = (4.0 * (p_im1 + p_ip1) - (p_im2 + p_ip2)) * (1.0 / 6.0);
            let s = &track.samples[i];
            let raw_alpha = (target - s.pos).dot(s.normal);

            let min_a = -(s.w_right - vehicle_half_width).max(0.5);
            let max_a = (s.w_left - vehicle_half_width).max(0.5);

            // Blend with SOR relaxation and project onto track boundaries
            let updated = alpha[i] + step_scale * (raw_alpha - alpha[i]);
            let clamped = updated.clamp(min_a, max_a);
            alpha[i] = clamped;

            let pt = s.pos + s.normal * clamped;
            px[i] = pt.x;
            py[i] = pt.y;
        }
    }

    // Finalize arc-lengths and signed curvatures
    for i in 0..TRACK_N {
        let im1 = (i + TRACK_N - 1) % TRACK_N;
        let ip1 = (i + 1) % TRACK_N;
        let p0 = Vec2::new(px[im1], py[im1]);
        let p1 = Vec2::new(px[i], py[i]);
        let p2 = Vec2::new(px[ip1], py[ip1]);
        ds[i] = (p2 - p1).length().max(0.25);
        curvature[i] = signed_curvature(p0, p1, p2);
    }

    let total_kappa2 = simd_curvature_energy(&curvature, &ds);
    LineSolution {
        alpha,
        points_x: px,
        points_y: py,
        ds,
        curvature,
        total_kappa2,
    }
}
