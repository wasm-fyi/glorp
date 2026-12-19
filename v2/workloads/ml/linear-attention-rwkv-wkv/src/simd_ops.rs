use core::arch::wasm32::*;

#[inline]
pub fn hsum_f32x4(v: v128) -> f32 {
    f32x4_extract_lane::<0>(v)
        + f32x4_extract_lane::<1>(v)
        + f32x4_extract_lane::<2>(v)
        + f32x4_extract_lane::<3>(v)
}

#[inline]
pub fn dot_f32x4(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len();
    debug_assert_eq!(n, b.len());
    debug_assert_eq!(n % 4, 0);
    let mut acc = f32x4_splat(0.0);
    let mut i = 0;
    while i < n {
        // SAFETY: i + 4 <= n and slices are valid f32 buffers
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f32x4_add(acc, f32x4_mul(va, vb));
        }
        i += 4;
    }
    hsum_f32x4(acc)
}

/// Matrix-vector multiply: out[row] = dot(mat[row * cols .. (row+1)*cols], x)
pub fn matvec_f32x4(mat: &[f32], x: &[f32], out: &mut [f32]) {
    let cols = x.len();
    let rows = out.len();
    debug_assert_eq!(mat.len(), rows * cols);
    for r in 0..rows {
        let row_slice = &mat[r * cols..(r + 1) * cols];
        out[r] = dot_f32x4(row_slice, x);
    }
}

/// Token-shift linear interpolation: out = mu * x + (1 - mu) * prev
pub fn token_shift_mix(x: &[f32], prev: &[f32], mu: &[f32], out: &mut [f32]) {
    let n = x.len();
    let ones = f32x4_splat(1.0);
    let mut i = 0;
    while i < n {
        unsafe {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let vp = v128_load(prev.as_ptr().add(i) as *const v128);
            let vm = v128_load(mu.as_ptr().add(i) as *const v128);
            let inv = f32x4_sub(ones, vm);
            let res = f32x4_add(f32x4_mul(vm, vx), f32x4_mul(inv, vp));
            v128_store(out.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 4;
    }
}

/// LayerNorm with affine gamma/beta using SIMD128 f32x4
pub fn layernorm_f32x4(x: &[f32], weight: &[f32], bias: &[f32], out: &mut [f32]) {
    let n = x.len();
    let mut sum_v = f32x4_splat(0.0);
    let mut i = 0;
    while i < n {
        unsafe {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            sum_v = f32x4_add(sum_v, vx);
        }
        i += 4;
    }
    let mean = hsum_f32x4(sum_v) / (n as f32);
    let vmean = f32x4_splat(mean);

    let mut var_v = f32x4_splat(0.0);
    i = 0;
    while i < n {
        unsafe {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let d = f32x4_sub(vx, vmean);
            var_v = f32x4_add(var_v, f32x4_mul(d, d));
        }
        i += 4;
    }
    let var = hsum_f32x4(var_v) / (n as f32);
    let inv_std = 1.0 / libm::sqrtf(var + 1e-5);
    let vinv = f32x4_splat(inv_std);

    i = 0;
    while i < n {
        unsafe {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let vw = v128_load(weight.as_ptr().add(i) as *const v128);
            let vb = v128_load(bias.as_ptr().add(i) as *const v128);
            let norm = f32x4_mul(f32x4_sub(vx, vmean), vinv);
            let res = f32x4_add(f32x4_mul(norm, vw), vb);
            v128_store(out.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 4;
    }
}

#[inline]
pub fn add_inplace_f32x4(dst: &mut [f32], src: &[f32]) {
    let n = dst.len();
    let mut i = 0;
    while i < n {
        unsafe {
            let vd = v128_load(dst.as_ptr().add(i) as *const v128);
            let vs = v128_load(src.as_ptr().add(i) as *const v128);
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, f32x4_add(vd, vs));
        }
        i += 4;
    }
}

#[inline]
pub fn sigmoid_f32(x: f32) -> f32 {
    if x >= 0.0 {
        let z = libm::expf(-x);
        1.0 / (1.0 + z)
    } else {
        let z = libm::expf(x);
        z / (1.0 + z)
    }
}

/// Quantize f32 slice using Wasm2 saturating float-to-int (`i32x4_trunc_sat_f32x4`).
pub fn quantize_to_i32_bytes(vals: &[f32], scale: f32, out_bytes: &mut [u8]) {
    let vscale = f32x4_splat(scale);
    let vmin = f32x4_splat(-1_000_000_000.0);
    let vmax = f32x4_splat(1_000_000_000.0);
    let mut i = 0;
    while i < vals.len() {
        unsafe {
            let v = v128_load(vals.as_ptr().add(i) as *const v128);
            let scaled = f32x4_min(f32x4_max(f32x4_mul(v, vscale), vmin), vmax);
            let qi = i32x4_trunc_sat_f32x4(scaled);
            v128_store(out_bytes.as_mut_ptr().add(i * 4) as *mut v128, qi);
        }
        i += 4;
    }
}
