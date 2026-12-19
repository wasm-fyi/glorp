//! Wasm 3.0 SIMD128 + Relaxed-SIMD compute kernels for BM3D.
//!
//! All relaxed-SIMD operations are strictly invoked within their IEEE/integer
//! deterministic domains (finite non-NaN floats, all-0/all-1 comparison masks,
//! indices in 0..15, weights in 0..127) so V8 and Wasmtime produce bit-exact
//! identical results.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Vectorized L2 squared distance between two 8x8 patches (64 f32 values)
/// with relaxed_min/relaxed_max clamping to avoid overflow/denormals.
#[inline]
pub fn patch_l2_sq_simd(a: &[f32; 64], b: &[f32; 64]) -> f32 {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut acc = f32x4_splat(0.0);
        let zero = f32x4_splat(0.0);
        let cap = f32x4_splat(65025.0);
        let mut i = 0usize;
        while i < 64 {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            let d = f32x4_sub(va, vb);
            let sq = f32x4_mul(d, d);
            let clamped = f32x4_relaxed_min(f32x4_relaxed_max(sq, zero), cap);
            acc = f32x4_add(acc, clamped);
            i += 4;
        }
        f32x4_extract_lane::<0>(acc)
            + f32x4_extract_lane::<1>(acc)
            + f32x4_extract_lane::<2>(acc)
            + f32x4_extract_lane::<3>(acc)
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0f32;
        for i in 0..64 {
            let d = a[i] - b[i];
            sum += d * d;
        }
        sum
    }
}

/// Vectorized Stage-1 collaborative hard thresholding on a 64-element DCT slice:
/// zeros coefficients with |x| < thresh (except optional DC element 0),
/// using Wasm 3.0 `i32x4_relaxed_laneselect` for branchless masking.
/// Returns the number of retained non-zero coefficients.
#[inline]
pub fn hard_threshold_slice_simd(slice: &mut [f32; 64], thresh: f32, keep_dc: bool) -> u32 {
    let saved_dc = slice[0];
    let mut nz: u32;

    #[cfg(target_arch = "wasm32")]
    unsafe {
        let v_th = f32x4_splat(thresh);
        let v_zero = f32x4_splat(0.0);
        let v_one = i32x4_splat(1);
        let v_izero = i32x4_splat(0);
        let mut cnt = i32x4_splat(0);

        let mut i = 0usize;
        while i < 64 {
            let v = v128_load(slice.as_ptr().add(i) as *const v128);
            let av = f32x4_abs(v);
            let mask = f32x4_ge(av, v_th);
            let kept = i32x4_relaxed_laneselect(v, v_zero, mask);
            v128_store(slice.as_mut_ptr().add(i) as *mut v128, kept);
            let inc = i32x4_relaxed_laneselect(v_one, v_izero, mask);
            cnt = i32x4_add(cnt, inc);
            i += 4;
        }
        nz = (i32x4_extract_lane::<0>(cnt)
            + i32x4_extract_lane::<1>(cnt)
            + i32x4_extract_lane::<2>(cnt)
            + i32x4_extract_lane::<3>(cnt)) as u32;
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        nz = 0;
        for x in slice.iter_mut() {
            if x.abs() < thresh {
                *x = 0.0;
            } else {
                nz += 1;
            }
        }
    }

    if keep_dc {
        if slice[0] == 0.0 && saved_dc != 0.0 {
            nz += 1;
        }
        slice[0] = saved_dc;
    }
    nz
}

/// Vectorized Kaiser-windowed patch aggregation into numerator and denominator buffers.
#[inline]
pub fn aggregate_patch_simd(
    num_buf: &mut [f32],
    den_buf: &mut [f32],
    img_w: usize,
    px: usize,
    py: usize,
    patch: &[f32; 64],
    kaiser: &[f32; 64],
    weight: f32,
) {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vw = f32x4_splat(weight);
        for r in 0..8 {
            let img_off = (py + r) * img_w + px;
            let p_off = r * 8;

            // Columns 0..4
            let vp0 = v128_load(patch.as_ptr().add(p_off) as *const v128);
            let vk0 = v128_load(kaiser.as_ptr().add(p_off) as *const v128);
            let wk0 = f32x4_mul(vk0, vw);
            let n0 = v128_load(num_buf.as_ptr().add(img_off) as *const v128);
            let d0 = v128_load(den_buf.as_ptr().add(img_off) as *const v128);
            v128_store(
                num_buf.as_mut_ptr().add(img_off) as *mut v128,
                f32x4_add(n0, f32x4_mul(vp0, wk0)),
            );
            v128_store(
                den_buf.as_mut_ptr().add(img_off) as *mut v128,
                f32x4_add(d0, wk0),
            );

            // Columns 4..8
            let vp1 = v128_load(patch.as_ptr().add(p_off + 4) as *const v128);
            let vk1 = v128_load(kaiser.as_ptr().add(p_off + 4) as *const v128);
            let wk1 = f32x4_mul(vk1, vw);
            let n1 = v128_load(num_buf.as_ptr().add(img_off + 4) as *const v128);
            let d1 = v128_load(den_buf.as_ptr().add(img_off + 4) as *const v128);
            v128_store(
                num_buf.as_mut_ptr().add(img_off + 4) as *mut v128,
                f32x4_add(n1, f32x4_mul(vp1, wk1)),
            );
            v128_store(
                den_buf.as_mut_ptr().add(img_off + 4) as *mut v128,
                f32x4_add(d1, wk1),
            );
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for r in 0..8 {
            let img_off = (py + r) * img_w + px;
            let p_off = r * 8;
            for c in 0..8 {
                let wk = kaiser[p_off + c] * weight;
                num_buf[img_off + c] += patch[p_off + c] * wk;
                den_buf[img_off + c] += wk;
            }
        }
    }
}

/// Normalize numerator/denominator buffers and clamp to [0.0, 255.0] using relaxed-simd.
pub fn normalize_and_clamp_simd(num_buf: &[f32], den_buf: &[f32], fallback: &[f32], out: &mut [f32]) {
    let n = out.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let eps = f32x4_splat(1e-8);
        let zero = f32x4_splat(0.0);
        let maxv = f32x4_splat(255.0);
        let mut i = 0usize;
        while i + 4 <= n {
            let vn = v128_load(num_buf.as_ptr().add(i) as *const v128);
            let vd = v128_load(den_buf.as_ptr().add(i) as *const v128);
            let vf = v128_load(fallback.as_ptr().add(i) as *const v128);
            let valid = f32x4_gt(vd, eps);
            let safe_d = i32x4_relaxed_laneselect(vd, f32x4_splat(1.0), valid);
            let ratio = f32x4_div(vn, safe_d);
            let picked = i32x4_relaxed_laneselect(ratio, vf, valid);
            let clamped = f32x4_relaxed_min(f32x4_relaxed_max(picked, zero), maxv);
            v128_store(out.as_mut_ptr().add(i) as *mut v128, clamped);
            i += 4;
        }
        while i < n {
            let v = if den_buf[i] > 1e-8 { num_buf[i] / den_buf[i] } else { fallback[i] };
            out[i] = v.clamp(0.0, 255.0);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            let v = if den_buf[i] > 1e-8 { num_buf[i] / den_buf[i] } else { fallback[i] };
            out[i] = v.clamp(0.0, 255.0);
        }
    }
}

/// Quantize f32 denoised image into u8 bytes using `i32x4_relaxed_trunc_f32x4_s`
/// and compute a perceptual relaxed-SIMD dot-product energy signature (deterministic domain).
pub fn quantize_and_energy_relaxed_simd(img: &[f32], out_u8: &mut [u8]) -> u32 {
    let n = img.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let half = f32x4_splat(0.5);
        let zero = f32x4_splat(0.0);
        let maxv = f32x4_splat(255.0);
        let lut = i8x16(3, 7, 13, 19, 29, 37, 43, 53, 61, 71, 79, 89, 97, 103, 113, 121);
        let mask0f = i8x16_splat(0x0F);
        let wt = i8x16(1, 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47);
        let mut dot_acc = i32x4_splat(0);

        let mut i = 0usize;
        while i + 16 <= n {
            let mut q = [0i32; 16];
            for k in 0..4 {
                let vf = v128_load(img.as_ptr().add(i + k * 4) as *const v128);
                let vc = f32x4_relaxed_min(f32x4_relaxed_max(f32x4_add(vf, half), zero), maxv);
                let vi = i32x4_relaxed_trunc_f32x4(vc);
                v128_store(q.as_mut_ptr().add(k * 4) as *mut v128, vi);
            }
            for k in 0..16 {
                out_u8[i + k] = q[k] as u8;
            }
            let bytes = v128_load(out_u8.as_ptr().add(i) as *const v128);
            let nib = v128_and(u8x16_shr(bytes, 4), mask0f);
            let mapped = i8x16_relaxed_swizzle(lut, nib);
            // wt strictly in [1, 47] <= 127 (deterministic i7x16 domain)
            dot_acc = i32x4_relaxed_dot_i8x16_i7x16_add(mapped, wt, dot_acc);
            i += 16;
        }
        (i32x4_extract_lane::<0>(dot_acc)
            .wrapping_add(i32x4_extract_lane::<1>(dot_acc).wrapping_mul(3))
            .wrapping_add(i32x4_extract_lane::<2>(dot_acc).wrapping_mul(7))
            .wrapping_add(i32x4_extract_lane::<3>(dot_acc).wrapping_mul(13))) as u32
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut s = 0u32;
        for i in 0..n {
            let b = (img[i] + 0.5).clamp(0.0, 255.0) as u8;
            out_u8[i] = b;
            s = s.wrapping_add(b as u32);
        }
        s
    }
}
