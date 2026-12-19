// Wasm 3.0 Relaxed-SIMD & SIMD128 vectorized helpers for level arrays,
// min-level computation, bulk resets, and deterministic matching digests.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Vectorized computation of min_level[v] = min(even_level[v], odd_level[v])
/// using Wasm 3.0 relaxed-simd laneselect and simd128 comparisons.
#[inline]
pub fn compute_min_levels(even: &[i32], odd: &[i32], out: &mut [i32]) {
    let n = even.len().min(odd.len()).min(out.len());
    #[cfg(target_arch = "wasm32")]
    {
        let mut i = 0usize;
        while i + 4 <= n {
            unsafe {
                let ve = v128_load(even.as_ptr().add(i) as *const v128);
                let vo = v128_load(odd.as_ptr().add(i) as *const v128);
                let lt_mask = i32x4_lt(ve, vo);
                let vmin = i32x4_relaxed_laneselect(ve, vo, lt_mask);
                v128_store(out.as_mut_ptr().add(i) as *mut v128, vmin);
            }
            i += 4;
        }
        while i < n {
            out[i] = even[i].min(odd[i]);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            out[i] = even[i].min(odd[i]);
        }
    }
}

/// Vectorized fill of i32 slices (used to reset even_level / odd_level / bud arrays).
#[inline]
pub fn fill_i32_simd(buf: &mut [i32], val: i32) {
    #[cfg(target_arch = "wasm32")]
    {
        let n = buf.len();
        let splat = i32x4_splat(val);
        let mut i = 0usize;
        while i + 4 <= n {
            unsafe {
                v128_store(buf.as_mut_ptr().add(i) as *mut v128, splat);
            }
            i += 4;
        }
        while i < n {
            buf[i] = val;
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        buf.fill(val);
    }
}

/// Vectorized count of unmatched vertices (mate[v] == -1) and matched checksum
/// using Wasm 3.0 relaxed-simd laneselect + f32x4_relaxed_madd spectral score.
pub fn summarize_matching_simd(mate: &[i32], degrees: &[i32]) -> (usize, u64) {
    let n = mate.len();
    let mut unmatched = 0usize;
    let mut acc: u64 = 0x9e3779b97f4a7c15;

    #[cfg(target_arch = "wasm32")]
    {
        let neg1 = i32x4_splat(-1);
        let ones = i32x4_splat(1);
        let zeros = i32x4_splat(0);
        let mut v_unmatched = i32x4_splat(0);
        let mut v_facc = f32x4_splat(0.0);
        let scale = f32x4_splat(0.0625);

        let mut i = 0usize;
        while i + 4 <= n {
            unsafe {
                let vm = v128_load(mate.as_ptr().add(i) as *const v128);
                let vd = v128_load(degrees.as_ptr().add(i) as *const v128);
                let is_free = i32x4_eq(vm, neg1);
                let inc = i32x4_relaxed_laneselect(ones, zeros, is_free);
                v_unmatched = i32x4_add(v_unmatched, inc);

                // Relaxed FMA combining degree and matched status for spectral fingerprint
                let fd = f32x4_convert_i32x4(vd);
                let fm = f32x4_convert_i32x4(i32x4_relaxed_laneselect(zeros, ones, is_free));
                v_facc = f32x4_relaxed_madd(fd, f32x4_mul(fm, scale), v_facc);

                let m0 = i32x4_extract_lane::<0>(vm) as u32 as u64;
                let m1 = i32x4_extract_lane::<1>(vm) as u32 as u64;
                let m2 = i32x4_extract_lane::<2>(vm) as u32 as u64;
                let m3 = i32x4_extract_lane::<3>(vm) as u32 as u64;
                let pack = (m0 ^ (m1 << 16)) ^ ((m2 << 32) ^ (m3 << 48));
                acc = acc.wrapping_mul(0xbf58476d1ce4e5b9) ^ pack;
            }
            i += 4;
        }

        unmatched += (i32x4_extract_lane::<0>(v_unmatched)
            + i32x4_extract_lane::<1>(v_unmatched)
            + i32x4_extract_lane::<2>(v_unmatched)
            + i32x4_extract_lane::<3>(v_unmatched)) as usize;

        let fsum = f32x4_extract_lane::<0>(v_facc)
            + f32x4_extract_lane::<1>(v_facc)
            + f32x4_extract_lane::<2>(v_facc)
            + f32x4_extract_lane::<3>(v_facc);
        // Round to integer tenths for exact cross-engine bit determinism
        let q = (fsum * 16.0) as i64 as u64;
        acc ^= q.wrapping_mul(0x94d049bb133111eb);

        while i < n {
            if mate[i] == -1 {
                unmatched += 1;
            }
            acc = acc.wrapping_mul(0xbf58476d1ce4e5b9) ^ (mate[i] as u32 as u64);
            i += 1;
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut fsum = 0.0f32;
        for i in 0..n {
            if mate[i] == -1 {
                unmatched += 1;
            } else {
                fsum += (degrees[i] as f32) * 0.0625;
            }
            acc = acc.wrapping_mul(0xbf58476d1ce4e5b9) ^ (mate[i] as u32 as u64);
        }
        let q = (fsum * 16.0) as i64 as u64;
        acc ^= q.wrapping_mul(0x94d049bb133111eb);
    }

    (unmatched, acc)
}
