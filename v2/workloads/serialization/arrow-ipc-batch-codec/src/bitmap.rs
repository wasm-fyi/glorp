use core::arch::wasm32::*;
use crate::arena::AlignedBuffer;

#[inline]
pub fn bitmap_byte_len(bit_len: usize) -> usize {
    (bit_len + 7) >> 3
}

/// Packs 1 byte-per-row validity flags (0 = null, nonzero = valid) into an Arrow
/// LSB-first validity bitmap using Wasm SIMD128 (`i8x16_ne` + `i8x16_bitmask`).
pub fn pack_bools_simd(flags: &[u8]) -> AlignedBuffer {
    let n = flags.len();
    let byte_len = bitmap_byte_len(n);
    let mut out = AlignedBuffer::zeroed(byte_len);
    let dst = out.as_mut_slice();

    let zero = i8x16_splat(0);
    let mut i = 0usize;
    let mut out_byte = 0usize;

    while i + 16 <= n {
        let v = unsafe { v128_load(flags.as_ptr().add(i) as *const v128) };
        let mask_vec = i8x16_ne(v, zero);
        let bits = i8x16_bitmask(mask_vec);
        dst[out_byte] = (bits & 0xFF) as u8;
        dst[out_byte + 1] = ((bits >> 8) & 0xFF) as u8;
        i += 16;
        out_byte += 2;
    }

    while i < n {
        if flags[i] != 0 {
            dst[i >> 3] |= 1u8 << (i & 7);
        }
        i += 1;
    }
    out
}

/// Generates an Arrow validity bitmap directly from an `i32` column by marking all
/// entries != `null_sentinel` as valid, packing 16 rows per SIMD iteration.
pub fn pack_i32_valid_simd(values: &[i32], null_sentinel: i32) -> AlignedBuffer {
    let n = values.len();
    let byte_len = bitmap_byte_len(n);
    let mut out = AlignedBuffer::zeroed(byte_len);
    let dst = out.as_mut_slice();

    let sent = i32x4_splat(null_sentinel);
    let mut i = 0usize;
    let mut out_byte = 0usize;

    while i + 16 <= n {
        unsafe {
            let p = values.as_ptr().add(i);
            let c0 = i32x4_ne(v128_load(p as *const v128), sent);
            let c1 = i32x4_ne(v128_load(p.add(4) as *const v128), sent);
            let c2 = i32x4_ne(v128_load(p.add(8) as *const v128), sent);
            let c3 = i32x4_ne(v128_load(p.add(12) as *const v128), sent);

            let p01 = i16x8_narrow_i32x4(c0, c1);
            let p23 = i16x8_narrow_i32x4(c2, c3);
            let packed = i8x16_narrow_i16x8(p01, p23);
            let bits = i8x16_bitmask(packed);
            dst[out_byte] = (bits & 0xFF) as u8;
            dst[out_byte + 1] = ((bits >> 8) & 0xFF) as u8;
        }
        i += 16;
        out_byte += 2;
    }

    while i < n {
        if values[i] != null_sentinel {
            dst[i >> 3] |= 1u8 << (i & 7);
        }
        i += 1;
    }
    out
}

/// Counts valid (set) bits in an Arrow validity bitmap using Wasm SIMD128 `i8x16_popcnt`
/// and widening pairwise horizontal additions (`u16x8_extadd_pairwise_u8x16`).
pub fn count_set_bits_simd(bitmap: &[u8], bit_len: usize) -> usize {
    let full_bytes = bit_len >> 3;
    let rem_bits = bit_len & 7;
    if bitmap.len() < bitmap_byte_len(bit_len) {
        return 0;
    }

    let mut total: usize = 0;
    let mut i = 0usize;
    let mut acc32 = u32x4_splat(0);

    while i + 16 <= full_bytes {
        let v = unsafe { v128_load(bitmap.as_ptr().add(i) as *const v128) };
        let pc8 = i8x16_popcnt(v);
        let pc16 = u16x8_extadd_pairwise_u8x16(pc8);
        let pc32 = u32x4_extadd_pairwise_u16x8(pc16);
        acc32 = u32x4_add(acc32, pc32);
        i += 16;
    }

    total += (u32x4_extract_lane::<0>(acc32)
        + u32x4_extract_lane::<1>(acc32)
        + u32x4_extract_lane::<2>(acc32)
        + u32x4_extract_lane::<3>(acc32)) as usize;

    while i < full_bytes {
        total += bitmap[i].count_ones() as usize;
        i += 1;
    }

    if rem_bits > 0 {
        let mask = (1u8 << rem_bits) - 1u8;
        total += (bitmap[full_bytes] & mask).count_ones() as usize;
    }
    total
}

/// Computes exact Arrow `FieldNode.null_count` via SIMD128 popcnt.
#[inline]
pub fn count_nulls_simd(bitmap: &[u8], bit_len: usize) -> usize {
    bit_len - count_set_bits_simd(bitmap, bit_len)
}

/// Combines two Arrow validity bitmaps with bitwise AND using Wasm SIMD128 `v128_and`.
pub fn and_bitmaps_simd(a: &[u8], b: &[u8], bit_len: usize) -> AlignedBuffer {
    let byte_len = bitmap_byte_len(bit_len);
    let mut out = AlignedBuffer::zeroed(byte_len);
    let dst = out.as_mut_slice();

    let mut i = 0usize;
    while i + 16 <= byte_len {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, v128_and(va, vb));
        }
        i += 16;
    }
    while i < byte_len {
        dst[i] = a[i] & b[i];
        i += 1;
    }
    if (bit_len & 7) != 0 {
        let mask = (1u8 << (bit_len & 7)) - 1u8;
        dst[byte_len - 1] &= mask;
    }
    out
}

/// Validates an Arrow 32-bit offset buffer (`Utf8` or `List`):
/// checks `offsets.len() == expected_len + 1`, `offsets[0] >= 0`,
/// non-decreasing monotonicity (`offsets[i] <= offsets[i+1]`) in 4-wide SIMD128 vectors,
/// and `offsets[last] <= max_data_len`.
pub fn validate_offsets_simd(offsets: &[i32], expected_len: usize, max_data_len: usize) -> bool {
    if offsets.len() != expected_len + 1 {
        return false;
    }
    if offsets[0] < 0 {
        return false;
    }
    let last = offsets[expected_len];
    if last < 0 || (last as usize) > max_data_len {
        return false;
    }

    let mut i = 0usize;
    while i + 4 < offsets.len() {
        unsafe {
            let prev = v128_load(offsets.as_ptr().add(i) as *const v128);
            let next = v128_load(offsets.as_ptr().add(i + 1) as *const v128);
            // Any lane where prev > next is a monotonicity violation
            let bad = i32x4_gt(prev, next);
            if v128_any_true(bad) {
                return false;
            }
        }
        i += 4;
    }

    while i + 1 < offsets.len() {
        if offsets[i] > offsets[i + 1] {
            return false;
        }
        i += 1;
    }
    true
}

/// Checks bit `idx` in an LSB-first Arrow validity bitmap.
#[inline]
pub fn bitmap_is_valid(bitmap: Option<&[u8]>, idx: usize) -> bool {
    match bitmap {
        None => true,
        Some(bm) => ((bm[idx >> 3] >> (idx & 7)) & 1) != 0,
    }
}

/// SIMD128 masked sum of an `i64` column using a validity bitmap (2 lanes per step).
pub fn sum_valid_i64_simd(values: &[i64], bitmap: Option<&[u8]>) -> i64 {
    let n = values.len();
    let mut acc = i64x2_splat(0);
    let mut i = 0usize;

    match bitmap {
        None => {
            while i + 2 <= n {
                let v = unsafe { v128_load(values.as_ptr().add(i) as *const v128) };
                acc = i64x2_add(acc, v);
                i += 2;
            }
        }
        Some(bm) => {
            while i + 2 <= n {
                let b0 = ((bm[i >> 3] >> (i & 7)) & 1) as i64;
                let b1 = ((bm[(i + 1) >> 3] >> ((i + 1) & 7)) & 1) as i64;
                let mask = i64x2(-b0, -b1);
                let v = unsafe { v128_load(values.as_ptr().add(i) as *const v128) };
                acc = i64x2_add(acc, v128_and(v, mask));
                i += 2;
            }
        }
    }

    let mut sum = i64x2_extract_lane::<0>(acc).wrapping_add(i64x2_extract_lane::<1>(acc));
    while i < n {
        if bitmap_is_valid(bitmap, i) {
            sum = sum.wrapping_add(values[i]);
        }
        i += 1;
    }
    sum
}

/// SIMD128 masked sum of an `f64` column using a validity bitmap (2 lanes per step).
pub fn sum_valid_f64_simd(values: &[f64], bitmap: Option<&[u8]>) -> f64 {
    let n = values.len();
    let mut acc = f64x2_splat(0.0);
    let zero = f64x2_splat(0.0);
    let mut i = 0usize;

    match bitmap {
        None => {
            while i + 2 <= n {
                let v = unsafe { v128_load(values.as_ptr().add(i) as *const v128) };
                acc = f64x2_add(acc, v);
                i += 2;
            }
        }
        Some(bm) => {
            while i + 2 <= n {
                let b0 = ((bm[i >> 3] >> (i & 7)) & 1) as i64;
                let b1 = ((bm[(i + 1) >> 3] >> ((i + 1) & 7)) & 1) as i64;
                let mask = i64x2(-b0, -b1);
                let v = unsafe { v128_load(values.as_ptr().add(i) as *const v128) };
                let filtered = v128_bitselect(v, zero, mask);
                acc = f64x2_add(acc, filtered);
                i += 2;
            }
        }
    }

    let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    while i < n {
        if bitmap_is_valid(bitmap, i) {
            sum += values[i];
        }
        i += 1;
    }
    sum
}
