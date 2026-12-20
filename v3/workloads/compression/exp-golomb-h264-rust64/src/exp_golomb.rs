use crate::bitstream::{BitReader, BitWriter};

/// ITU-T H.264 Table 9-4: coded_block_pattern mapping for Intra_4x4 / Intra_8x8 and Inter macroblocks.
#[rustfmt::skip]
const CBP_INTRA: [u8; 48] = [
    47, 31, 15,  0, 23, 27, 29, 30,
     7, 11, 13, 14, 39, 43, 45, 46,
    16,  3,  5, 10, 12, 19, 21, 26,
    28, 35, 37, 42, 44,  1,  2,  4,
     8, 17, 18, 20, 24,  6,  9, 22,
    25, 32, 33, 34, 36, 40, 38, 41,
];

#[rustfmt::skip]
const CBP_INTER: [u8; 48] = [
     0, 16,  1,  2,  4,  8, 32,  3,
     5, 10, 12, 15, 47,  7, 11, 13,
    14,  6,  9, 31, 35, 37, 42, 44,
    33, 34, 36, 40, 39, 43, 45, 46,
    17, 18, 20, 24, 19, 21, 26, 28,
    23, 27, 29, 30, 22, 25, 38, 41,
];

/// Encode 0th-order unsigned Exponential-Golomb `ue(v)` per H.264 Section 9.1.
pub fn write_ue(w: &mut BitWriter<'_>, val: u32) -> bool {
    if val == u32::MAX {
        // 32-bit suffix boundary: code_num = 2^32 (32 leading zeros + 1 + 32 zeros)
        if !w.write_bits(0, 32) {
            return false;
        }
        if !w.write_bit(1) {
            return false;
        }
        return w.write_bits(0, 32);
    }
    let code_num = val + 1;
    let bit_len = 32 - code_num.leading_zeros();
    let leading_zeros = bit_len - 1;
    if leading_zeros > 0 && !w.write_bits(0, leading_zeros) {
        return false;
    }
    w.write_bits(code_num, bit_len)
}

/// Decode 0th-order unsigned Exponential-Golomb `ue(v)`.
pub fn read_ue(r: &mut BitReader<'_>) -> Option<u32> {
    let lz = r.scan_leading_zeros_and_stop_bit()?;
    if lz == 0 {
        return Some(0);
    }
    if lz > 31 {
        return None;
    }
    let suffix = r.read_bits(lz)?;
    let base = (1u32 << lz) - 1;
    base.checked_add(suffix)
}

/// Map signed syntax element `se(v)` to `code_num` per H.264 Table 9-3.
/// 0 -> 0, 1 -> 1, -1 -> 2, 2 -> 3, -2 -> 4, ...
#[inline]
pub fn signed_to_code_num(val: i32) -> u32 {
    if val <= 0 {
        let abs_v = val.wrapping_neg() as u32;
        abs_v << 1
    } else {
        ((val as u32) << 1) - 1
    }
}

/// Inverse map `code_num` to signed syntax element `se(v)`.
#[inline]
pub fn code_num_to_signed(code_num: u32) -> i32 {
    let mag = ((code_num >> 1) + (code_num & 1)) as i32;
    if (code_num & 1) != 0 {
        mag
    } else {
        mag.wrapping_neg()
    }
}

/// Encode 0th-order signed Exponential-Golomb `se(v)`.
#[inline]
pub fn write_se(w: &mut BitWriter<'_>, val: i32) -> bool {
    write_ue(w, signed_to_code_num(val))
}

/// Decode 0th-order signed Exponential-Golomb `se(v)`.
#[inline]
pub fn read_se(r: &mut BitReader<'_>) -> Option<i32> {
    let code_num = read_ue(r)?;
    Some(code_num_to_signed(code_num))
}

/// Encode truncated Exponential-Golomb `te(v)` for upper bound `range >= 1`.
pub fn write_te(w: &mut BitWriter<'_>, val: u32, range: u32) -> bool {
    if range <= 1 {
        w.write_bit(1u32.saturating_sub(val) & 1)
    } else {
        write_ue(w, val)
    }
}

/// Decode truncated Exponential-Golomb `te(v)`.
pub fn read_te(r: &mut BitReader<'_>, range: u32) -> Option<u32> {
    if range <= 1 {
        let b = r.read_bit()?;
        Some(1 - b)
    } else {
        read_ue(r)
    }
}

/// Encode mapped Exponential-Golomb `me(v)` for H.264 `coded_block_pattern`.
pub fn write_me_cbp(w: &mut BitWriter<'_>, cbp: u8, intra: bool) -> bool {
    let table = if intra { &CBP_INTRA } else { &CBP_INTER };
    let mut idx = 0usize;
    while idx < table.len() {
        if table[idx] == cbp {
            return write_ue(w, idx as u32);
        }
        idx += 1;
    }
    false
}

/// Decode mapped Exponential-Golomb `me(v)` for H.264 `coded_block_pattern`.
pub fn read_me_cbp(r: &mut BitReader<'_>, intra: bool) -> Option<u8> {
    let code_num = read_ue(r)? as usize;
    let table = if intra { &CBP_INTRA } else { &CBP_INTER };
    table.get(code_num).copied()
}
