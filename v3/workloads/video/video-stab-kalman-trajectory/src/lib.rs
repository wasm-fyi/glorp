mod features;
mod kalman;
mod ransac_motion;
mod warp;

use features::{track_features_lk, FeaturePair, FRAME_BYTES, FRAME_H, FRAME_W, MAX_FEATURES};
use kalman::{kalman_rts_smooth_trajectory, solve_crop_constrained_transforms, PoseState, NUM_FRAMES};
use libm::{cos, round, sin};
use nalgebra::Matrix3;
use ransac_motion::{estimate_interframe_motion, Motion2D};
use warp::warp_frame_bilinear;
use xxhash_rust::xxh64::xxh64;

extern "C" {
    fn stab_mem_reset();
    fn stab_store_raw_frame(frame_idx: i32, src_ptr: i32, nbytes: i32);
    fn stab_load_raw_frame(frame_idx: i32, dst_ptr: i32, nbytes: i32);
    fn stab_store_warped_frame(frame_idx: i32, src_ptr: i32, nbytes: i32);
    fn stab_load_warped_frame(frame_idx: i32, dst_ptr: i32, nbytes: i32);
}

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

/// Synthesizes a shaky handheld video frame with smooth camera pan + high-frequency tremor
/// plus a fast-moving foreground sprite (to challenge RANSAC outlier rejection).
fn synthesize_shaky_frame(t: usize, out: &mut [u8; FRAME_BYTES]) {
    let tf = t as f64;
    // Smooth pan + handheld 4.5 Hz / 7.2 Hz tremor
    let cam_x = 0.55 * tf + 2.4 * sin(tf * 1.45) + 0.9 * cos(tf * 2.6);
    let cam_y = -0.30 * tf + 1.8 * cos(tf * 1.75) - 0.7 * sin(tf * 2.9);
    let cam_th = 0.025 * sin(tf * 1.6);
    let c = cos(cam_th);
    let s = sin(cam_th);
    let cx = (FRAME_W as f64) * 0.5;
    let cy = (FRAME_H as f64) * 0.5;

    for y in 0..FRAME_H {
        for x in 0..FRAME_W {
            let rx = (x as f64) - cx;
            let ry = (y as f64) - cy;
            let wx = c * rx - s * ry + cx + cam_x;
            let wy = s * rx + c * ry + cy + cam_y;

            // Rich multi-octave textured scene (buildings + grid + diagonal edges)
            let bg = 118.0
                + 40.0 * sin(wx * 0.14 + wy * 0.06)
                + 28.0 * cos(wy * 0.19 - wx * 0.05)
                + 18.0 * sin((wx - wy) * 0.33)
                + 12.0 * cos(wx * 0.48) * sin(wy * 0.45);

            // Moving foreground car/pedestrian sprite (creates RANSAC outliers)
            let sx = (x as f64) - (22.0 + tf * 1.9);
            let sy = (y as f64) - (42.0 + 0.4 * tf);
            let lum = if sx >= 0.0 && sx < 20.0 && sy >= 0.0 && sy < 14.0 {
                160.0 + 35.0 * sin(sx * 0.7) * cos(sy * 0.6)
            } else {
                bg
            };

            out[y * FRAME_W + x] = round(lum).clamp(8.0, 248.0) as u8;
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { stab_mem_reset() };

    let mut frame_a = [0u8; FRAME_BYTES];
    let mut frame_b = [0u8; FRAME_BYTES];
    let mut warped = [0u8; FRAME_BYTES];

    for t in 0..NUM_FRAMES {
        synthesize_shaky_frame(t, &mut frame_a);
        unsafe {
            stab_store_raw_frame(t as i32, frame_a.as_ptr() as i32, FRAME_BYTES as i32);
        }
    }

    let mut pairs = [FeaturePair {
        x0: 0.0,
        y0: 0.0,
        x1: 0.0,
        y1: 0.0,
        score: 0.0,
    }; MAX_FEATURES];
    let mut deltas = [Motion2D::default(); NUM_FRAMES];
    deltas[0].dscale = 1.0;

    let mut total_features: u64 = 0;
    let mut total_inliers: u64 = 0;

    unsafe { stab_load_raw_frame(0, frame_a.as_mut_ptr() as i32, FRAME_BYTES as i32) };
    for t in 1..NUM_FRAMES {
        unsafe { stab_load_raw_frame(t as i32, frame_b.as_mut_ptr() as i32, FRAME_BYTES as i32) };
        let nf = track_features_lk(&frame_a, &frame_b, &mut pairs);
        let mot = estimate_interframe_motion(&pairs, nf);
        deltas[t] = mot;
        total_features += nf as u64;
        total_inliers += mot.inliers as u64;
        frame_a = frame_b;
    }

    let mut raw_traj = [PoseState::default(); NUM_FRAMES];
    let mut smooth_traj = [PoseState::default(); NUM_FRAMES];
    kalman_rts_smooth_trajectory(&deltas, &mut raw_traj, &mut smooth_traj);

    let mut warps = [Matrix3::<f64>::identity(); NUM_FRAMES];
    let crop_zoom = solve_crop_constrained_transforms(&raw_traj, &smooth_traj, &mut warps);

    let mut total_oob: u64 = 0;
    let mut h: u64 = 14695981039346656037;

    for t in 0..NUM_FRAMES {
        unsafe { stab_load_raw_frame(t as i32, frame_a.as_mut_ptr() as i32, FRAME_BYTES as i32) };
        let oob = warp_frame_bilinear(&frame_a, &warps[t], &mut warped);
        total_oob += oob as u64;
        unsafe {
            stab_store_warped_frame(t as i32, warped.as_ptr() as i32, FRAME_BYTES as i32);
            stab_load_warped_frame(t as i32, frame_b.as_mut_ptr() as i32, FRAME_BYTES as i32);
        }
        let fh = xxh64(&frame_b, t as u64);
        h = mix64(h, fh);
        h = mix64(h, (round(smooth_traj[t].x * 1000.0) as i64) as u64);
        h = mix64(h, (round(smooth_traj[t].y * 1000.0) as i64) as u64);
        h = mix64(h, (round(smooth_traj[t].theta * 100000.0) as i64) as u64);
    }

    h = mix64(h, total_features);
    h = mix64(h, total_inliers);
    h = mix64(h, total_oob);
    h = mix64(h, (round(crop_zoom * 10000.0) as i64) as u64);
    h
}
