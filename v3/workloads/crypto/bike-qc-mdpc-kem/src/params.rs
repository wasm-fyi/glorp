pub const R_BITS: usize = 12323;
pub const R_WORDS: usize = (R_BITS + 63) / 64; // 193
pub const R_BYTES: usize = (R_BITS + 7) / 8;   // 1541
pub const TOP_WORD_BITS: usize = R_BITS - (R_WORDS - 1) * 64; // 35
pub const TOP_WORD_MASK: u64 = (1u64 << TOP_WORD_BITS) - 1;

pub const D_WEIGHT: usize = 71;
pub const T_ERR: usize = 134;

pub const NB_ITER: usize = 5;
pub const TAU: u8 = 3;

/// BIKE Level-1 affine threshold rule: max(floor(0.0069722 * S + 13.530), 36)
#[inline]
pub fn bgf_threshold(syndrome_weight: usize) -> u8 {
    let val = (69722usize * syndrome_weight + 135300000usize) / 10000000usize;
    let clamped = if val < 36 { 36 } else { val };
    clamped as u8
}
