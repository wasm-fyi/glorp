use core::arch::wasm32::*;

/// Applies RFC 6455 4-byte XOR mask/unmask in-place using Wasm 3.0 Relaxed SIMD
/// (`i8x16_relaxed_swizzle` broadcasts the 4-byte key cyclically across 16 lanes).
pub fn apply_ws_mask_relaxed(data: &mut [u8], mask: [u8; 4], offset: usize) {
    let rot = offset & 3;
    let rot_mask = [
        mask[rot & 3],
        mask[(rot + 1) & 3],
        mask[(rot + 2) & 3],
        mask[(rot + 3) & 3],
    ];

    let chunks = data.len() / 16;
    let rem_start = chunks * 16;

    if chunks > 0 {
        let key_src = u8x16(
            rot_mask[0], rot_mask[1], rot_mask[2], rot_mask[3],
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        );
        let perm_idx = i8x16(0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3);
        let key_vec = i8x16_relaxed_swizzle(key_src, perm_idx);

        for c in 0..chunks {
            let ptr = data[c * 16..].as_mut_ptr() as *mut v128;
            // SAFETY: c * 16 + 16 <= data.len()
            unsafe {
                let v = v128_load(ptr);
                v128_store(ptr, v128_xor(v, key_vec));
            }
        }
    }

    for i in rem_start..data.len() {
        data[i] ^= rot_mask[(i - rem_start) & 3];
    }
}

/// Computes a fast Relaxed-SIMD digest & high-bit byte count over decoded payload
/// using `i8x16_relaxed_laneselect` and `i32x4_relaxed_dot_i8x16_i7x16_add`.
pub fn scan_payload_relaxed(data: &[u8]) -> (u32, u32) {
    let mut non_ascii = 0u32;
    let mut dot_acc = i32x4_splat(0);

    let chunks = data.len() / 16;
    let high_mask = i8x16_splat(-128);
    let ones = i8x16_splat(1);
    let zeros = i8x16_splat(0);
    let weights = i8x16(1, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53);

    for c in 0..chunks {
        let ptr = data[c * 16..].as_ptr() as *const v128;
        // SAFETY: c * 16 + 16 <= data.len()
        let v = unsafe { v128_load(ptr) };
        // Signed MSB check -> relaxed laneselect selects 1 for >= 0x80 bytes
        let msb = i8x16_lt(v, zeros);
        let flagged = i8x16_relaxed_laneselect(ones, zeros, msb);
        let s = i16x8_extadd_pairwise_i8x16(flagged);
        let s32 = i32x4_extadd_pairwise_i16x8(s);
        non_ascii += (i32x4_extract_lane::<0>(s32)
            + i32x4_extract_lane::<1>(s32)
            + i32x4_extract_lane::<2>(s32)
            + i32x4_extract_lane::<3>(s32)) as u32;

        let masked = v128_andnot(v, high_mask);
        dot_acc = i32x4_relaxed_dot_i8x16_i7x16_add(weights, masked, dot_acc);
    }

    let mut dot_sum = i32x4_extract_lane::<0>(dot_acc)
        .wrapping_add(i32x4_extract_lane::<1>(dot_acc))
        .wrapping_add(i32x4_extract_lane::<2>(dot_acc))
        .wrapping_add(i32x4_extract_lane::<3>(dot_acc)) as u32;

    for &b in &data[chunks * 16..] {
        if (b & 0x80) != 0 {
            non_ascii += 1;
        }
        dot_sum = dot_sum.wrapping_mul(131).wrapping_add(u32::from(b));
    }

    (non_ascii, dot_sum)
}
