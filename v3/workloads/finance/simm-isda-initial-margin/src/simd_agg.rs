//! Wasm 3.0 Relaxed-SIMD, Non-Trapping FP-to-Int, and Memory64 FFI Acceleration Layer.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::{
    f32x4, f32x4_extract_lane, f32x4_relaxed_madd, f64x2_extract_lane, f64x2_relaxed_madd,
    f64x2_splat, i32x4_extract_lane, i32x4_trunc_sat_f32x4, v128_load,
};

#[link(wasm_import_module = "env")]
extern "C" {
    pub fn simm_m64_reset();
    pub fn simm_m64_store_vec(slot: i32, src_ptr: *const f64, len: i32);
    pub fn simm_m64_store_mat(slot: i32, src_ptr: *const f64, total_elems: i32);
    pub fn simm_m64_quad_form(vec_slot: i32, mat_slot: i32, n: i32) -> f64;
    pub fn simm_m64_record_ledger(
        idx: i32,
        im_total: f64,
        im_ratesfx: f64,
        im_credit: f64,
        im_eq: f64,
        im_cm: f64,
        call_amt: f64,
        euler_err: f64,
    );
    pub fn simm_m64_ledger_digest(count: i32) -> u64;
}

/// Reset the 64-bit SIMM risk-matrix and margin-ledger arena via bulk-memory fill.
#[inline]
pub fn m64_reset() {
    unsafe { simm_m64_reset() }
}

/// Evaluate quadratic form v^T * M * v in the Wasm 3.0 Memory64 arena using f64x2.relaxed_madd.
#[inline]
pub fn m64_quadratic_form(vec_slot: i32, mat_slot: i32, v: &[f64], mat: &[f64]) -> f64 {
    let n = v.len();
    debug_assert_eq!(mat.len(), n * n);
    if n == 0 {
        return 0.0;
    }
    unsafe {
        simm_m64_store_vec(vec_slot, v.as_ptr(), n as i32);
        simm_m64_store_mat(mat_slot, mat.as_ptr(), (n * n) as i32);
        simm_m64_quad_form(vec_slot, mat_slot, n as i32)
    }
}

/// Record one netting set's bilateral margin summary into the memory64 ledger.
#[inline]
#[allow(clippy::too_many_arguments)]
pub fn m64_record_ledger(
    idx: usize,
    im_total: f64,
    im_ratesfx: f64,
    im_credit: f64,
    im_eq: f64,
    im_cm: f64,
    call_amt: f64,
    euler_err: f64,
) {
    unsafe {
        simm_m64_record_ledger(
            idx as i32,
            im_total,
            im_ratesfx,
            im_credit,
            im_eq,
            im_cm,
            call_amt,
            euler_err,
        );
    }
}

/// Read the quantized FNV-1a digest of the memory64 margin ledger.
#[inline]
pub fn m64_ledger_digest(count: usize) -> u64 {
    unsafe { simm_m64_ledger_digest(count as i32) }
}

/// Relaxed-SIMD f64x2 dot product (uses `f64x2.relaxed_madd` on wasm32).
#[inline]
pub fn simd_dot_f64(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len().min(b.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut acc = f64x2_splat(0.0);
        let mut i = 0usize;
        let n2 = n & !1;
        while i < n2 {
            let va = v128_load(a.as_ptr().add(i) as *const _);
            let vb = v128_load(b.as_ptr().add(i) as *const _);
            acc = f64x2_relaxed_madd(va, vb, acc);
            i += 2;
        }
        let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        if i < n {
            sum += *a.get_unchecked(i) * *b.get_unchecked(i);
        }
        sum
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0;
        for i in 0..n {
            sum += a[i] * b[i];
        }
        sum
    }
}

/// Relaxed-SIMD local quadratic form v^T * M * v in wasm32 memory.
#[inline]
pub fn simd_quad_form_local(v: &[f64], mat: &[f64], n: usize) -> f64 {
    let mut total = 0.0;
    for i in 0..n {
        let vi = v[i];
        if vi == 0.0 {
            continue;
        }
        let row = &mat[i * n..(i + 1) * n];
        total += vi * simd_dot_f64(row, v);
    }
    total
}

/// Relaxed-SIMD f32x4 risk-weighted sensitivity scaling & saturating basis-point quantization.
/// Exercises `f32x4.relaxed_madd` and `i32x4.trunc_sat_f32x4_s` (nontrapping-fptoint).
#[inline]
pub fn simd_quantize_4_margins(m: [f64; 4], scale: f32, offset: f32) -> [i32; 4] {
    #[cfg(target_arch = "wasm32")]
    {
        let v = f32x4(m[0] as f32, m[1] as f32, m[2] as f32, m[3] as f32);
        let s = f32x4(scale, scale, scale, scale);
        let o = f32x4(offset, offset, offset, offset);
        let scaled = f32x4_relaxed_madd(v, s, o);
        let rounded = f32x4(
            libm::rintf(f32x4_extract_lane::<0>(scaled)),
            libm::rintf(f32x4_extract_lane::<1>(scaled)),
            libm::rintf(f32x4_extract_lane::<2>(scaled)),
            libm::rintf(f32x4_extract_lane::<3>(scaled)),
        );
        let sat = i32x4_trunc_sat_f32x4(rounded);
        [
            i32x4_extract_lane::<0>(sat),
            i32x4_extract_lane::<1>(sat),
            i32x4_extract_lane::<2>(sat),
            i32x4_extract_lane::<3>(sat),
        ]
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        [
            libm::rintf(m[0] as f32 * scale + offset) as i32,
            libm::rintf(m[1] as f32 * scale + offset) as i32,
            libm::rintf(m[2] as f32 * scale + offset) as i32,
            libm::rintf(m[3] as f32 * scale + offset) as i32,
        ]
    }
}
