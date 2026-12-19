use core::arch::wasm32::*;

/// Vectorized Red-Black SOR step on a row of the Poisson grid using Wasm 3.0
/// `f32x4.relaxed_madd`, `f32x4.relaxed_min/max`, and `i32x4.relaxed_laneselect`.
///
/// Updates 4 columns at a time and blends with the unknown-region mask `u32x4`
/// (all-1s for unknown pixels, 0 for Dirichlet FG/BG boundary pixels).
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn poisson_sor_row_relaxed(
    alpha: &mut [f32],
    div_v: &[f32],
    unk_mask: &[u32],
    w: usize,
    y: usize,
    parity: usize,
    omega: f32,
) -> f32 {
    let row = y * w;
    let v_omega = f32x4_splat(omega);
    let v_one_minus_omega = f32x4_splat(1.0 - omega);
    let v_quarter = f32x4_splat(0.25);
    let v_zero = f32x4_splat(0.0);
    let v_one = f32x4_splat(1.0);
    let v_parity = ((y + parity) & 1) as i32;
    let mut diff_acc = f32x4_splat(0.0);

    // Checkerboard mask for 4 consecutive x lanes: [x, x+1, x+2, x+3]
    // Even (y+parity) => update even x (lanes 0, 2); Odd => update odd x (lanes 1, 3)
    let parity_mask = if v_parity == 0 {
        i32x4(-1, 0, -1, 0)
    } else {
        i32x4(0, -1, 0, -1)
    };

    let mut x = 1usize;
    while x + 4 <= w - 1 {
        let idx = row + x;
        let up = v128_load(alpha.as_ptr().add(idx - w) as *const v128);
        let dn = v128_load(alpha.as_ptr().add(idx + w) as *const v128);
        let lt = v128_load(alpha.as_ptr().add(idx - 1) as *const v128);
        let rt = v128_load(alpha.as_ptr().add(idx + 1) as *const v128);
        let dv = v128_load(div_v.as_ptr().add(idx) as *const v128);
        let old = v128_load(alpha.as_ptr().add(idx) as *const v128);

        let sum_nb = f32x4_add(f32x4_add(up, dn), f32x4_add(lt, rt));
        let gs = f32x4_mul(f32x4_sub(sum_nb, dv), v_quarter);
        let sor = f32x4_relaxed_madd(v_omega, gs, f32x4_mul(v_one_minus_omega, old));
        let clamped = f32x4_relaxed_min(v_one, f32x4_relaxed_max(v_zero, sor));

        let um = v128_load(unk_mask.as_ptr().add(idx) as *const v128);
        // Active lane iff unknown AND matches checkerboard parity
        let active_mask = v128_and(um, parity_mask);
        let next = i32x4_relaxed_laneselect(clamped, old, active_mask);
        v128_store(alpha.as_mut_ptr().add(idx) as *mut v128, next);

        let delta = f32x4_abs(f32x4_sub(next, old));
        diff_acc = f32x4_add(diff_acc, delta);
        x += 4;
    }

    let mut diff_sum = f32x4_extract_lane::<0>(diff_acc)
        + f32x4_extract_lane::<1>(diff_acc)
        + f32x4_extract_lane::<2>(diff_acc)
        + f32x4_extract_lane::<3>(diff_acc);

    while x < w - 1 {
        let idx = row + x;
        if unk_mask[idx] != 0 && ((x + y) & 1) == parity {
            let old = alpha[idx];
            let gs = 0.25 * (alpha[idx - w] + alpha[idx + w] + alpha[idx - 1] + alpha[idx + 1] - div_v[idx]);
            let next = ((1.0 - omega) * old + omega * gs).clamp(0.0, 1.0);
            alpha[idx] = next;
            diff_sum += (next - old).abs();
        }
        x += 1;
    }

    diff_sum
}

/// Quantizes floating-point alpha matte `[0, 1]` to `u8` using relaxed-SIMD FMA.
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn quantize_alpha_relaxed(src: &[f32], dst: &mut [u8]) {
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
