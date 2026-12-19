use core::arch::wasm32::*;

/// Computes squared L2 distance (SSD) between two 5x5 RGB patches (75 floats)
/// using Wasm 3.0 `f32x4.relaxed_madd` with early-exit against `best_dist`.
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn patch_ssd_5x5_relaxed(
    img: &[f32],
    w: usize,
    ax: usize,
    ay: usize,
    bx: usize,
    by: usize,
    best_dist: f32,
) -> f32 {
    let mut acc = f32x4_splat(0.0);
    let stride = w * 3;
    let a_base = (ay - 2) * stride + (ax - 2) * 3;
    let b_base = (by - 2) * stride + (bx - 2) * 3;

    // Each row of a 5x5 RGB patch is 15 floats = 3 * f32x4 (12 floats) + 3 scalar floats.
    for dy in 0..5 {
        let ra = a_base + dy * stride;
        let rb = b_base + dy * stride;

        let pa0 = v128_load(img.as_ptr().add(ra) as *const v128);
        let pb0 = v128_load(img.as_ptr().add(rb) as *const v128);
        let d0 = f32x4_sub(pa0, pb0);
        acc = f32x4_relaxed_madd(d0, d0, acc);

        let pa1 = v128_load(img.as_ptr().add(ra + 4) as *const v128);
        let pb1 = v128_load(img.as_ptr().add(rb + 4) as *const v128);
        let d1 = f32x4_sub(pa1, pb1);
        acc = f32x4_relaxed_madd(d1, d1, acc);

        let pa2 = v128_load(img.as_ptr().add(ra + 8) as *const v128);
        let pb2 = v128_load(img.as_ptr().add(rb + 8) as *const v128);
        let d2 = f32x4_sub(pa2, pb2);
        acc = f32x4_relaxed_madd(d2, d2, acc);

        let mut tail = 0.0f32;
        for k in 12..15 {
            let d = *img.get_unchecked(ra + k) - *img.get_unchecked(rb + k);
            tail += d * d;
        }
        let partial = f32x4_extract_lane::<0>(acc)
            + f32x4_extract_lane::<1>(acc)
            + f32x4_extract_lane::<2>(acc)
            + f32x4_extract_lane::<3>(acc)
            + tail;
        if partial >= best_dist {
            return partial;
        }
        acc = f32x4(partial, 0.0, 0.0, 0.0);
    }

    f32x4_extract_lane::<0>(acc)
}

/// Relaxed-SIMD weighted accumulation of a 5x5 RGB patch into vote buffers.
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn accumulate_patch_vote_relaxed(
    src: &[f32],
    w: usize,
    sx: usize,
    sy: usize,
    weight: f32,
    acc_rgb: &mut [f32],
    acc_w: &mut [f32],
    tx: usize,
    ty: usize,
) {
    let vw = f32x4_splat(weight);
    let stride = w * 3;
    for dy in 0..5 {
        let s_row = (sy + dy - 2) * stride + (sx - 2) * 3;
        let t_row = (ty + dy - 2) * stride + (tx - 2) * 3;
        let tw_row = (ty + dy - 2) * w + (tx - 2);

        // First 12 floats (4 RGB pixels) vectorized with f32x4.relaxed_madd
        for off in (0..12).step_by(4) {
            let vs = v128_load(src.as_ptr().add(s_row + off) as *const v128);
            let va = v128_load(acc_rgb.as_ptr().add(t_row + off) as *const v128);
            let res = f32x4_relaxed_madd(vw, vs, va);
            v128_store(acc_rgb.as_mut_ptr().add(t_row + off) as *mut v128, res);
        }
        // Remaining 3 floats (5th pixel)
        for off in 12..15 {
            *acc_rgb.get_unchecked_mut(t_row + off) +=
                weight * *src.get_unchecked(s_row + off);
        }
        for dx in 0..5 {
            *acc_w.get_unchecked_mut(tw_row + dx) += weight;
        }
    }
}

/// Quantizes RGB f32 image to u8 via relaxed-SIMD FMA and clamping.
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn quantize_rgb_relaxed(src: &[f32], dst: &mut [u8]) {
    let v255 = f32x4_splat(255.0);
    let vhalf = f32x4_splat(0.5);
    let vzero = f32x4_splat(0.0);
    let mut i = 0;
    while i + 4 <= src.len() {
        let v = v128_load(src.as_ptr().add(i) as *const v128);
        let scaled = f32x4_relaxed_madd(v, v255, vhalf);
        let clamped = f32x4_relaxed_min(v255, f32x4_relaxed_max(vzero, scaled));
        let iv = i32x4_trunc_sat_f32x4(clamped);
        dst[i] = i32x4_extract_lane::<0>(iv) as u8;
        dst[i + 1] = i32x4_extract_lane::<1>(iv) as u8;
        dst[i + 2] = i32x4_extract_lane::<2>(iv) as u8;
        dst[i + 3] = i32x4_extract_lane::<3>(iv) as u8;
        i += 4;
    }
    while i < src.len() {
        dst[i] = (src[i] * 255.0 + 0.5).clamp(0.0, 255.0) as u8;
        i += 1;
    }
}
