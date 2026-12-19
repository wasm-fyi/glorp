use core::arch::wasm32::*;
use sha3::digest::{ExtendableOutput, Update, XofReader};
use sha3::Shake128;

pub const N: usize = 640;
pub const NBAR: usize = 8;
pub const LOGQ: usize = 15;
pub const Q_MASK: u16 = (1 << LOGQ) - 1;
pub const STRIPE_ROWS: usize = 4;

// FrodoKEM-640 CDT Gaussian table (sigma = 2.8, support [-12, 12])
const CDF_TABLE: [u16; 13] = [
    4643, 13363, 20579, 25843, 29227, 31145, 32103, 32525, 32689, 32745, 32762, 32766, 32767,
];

#[inline(never)]
pub fn sample_n_pair(r0: u16, r1: u16) -> (i16, i16) {
    let sample_one = |r: u16| -> i16 {
        let prnd = r >> 1;
        let sign = (r & 1) as i16;
        let mut s: i16 = 0;
        for &c in &CDF_TABLE[..12] {
            if prnd > c {
                s += 1;
            }
        }
        let neg_mask = sign.wrapping_neg(); // 0 or -1
        (neg_mask ^ s).wrapping_add(sign)
    };
    (sample_one(r0), sample_one(r1))
}

pub fn sample_matrix_from_bytes(out: &mut [i16], bytes: &[u8]) {
    let mut i = 0;
    while i + 1 < out.len() {
        let r0 = u16::from_le_bytes([bytes[i * 2], bytes[i * 2 + 1]]);
        let r1 = u16::from_le_bytes([bytes[(i + 1) * 2], bytes[(i + 1) * 2 + 1]]);
        let (s0, s1) = sample_n_pair(r0, r1);
        out[i] = s0;
        out[i + 1] = s1;
        i += 2;
    }
    if i < out.len() {
        let r0 = u16::from_le_bytes([bytes[i * 2], bytes[i * 2 + 1]]);
        let (s0, _) = sample_n_pair(r0, 0);
        out[i] = s0;
    }
}

pub fn gen_a_stripe(seed_a: &[u8; 16], start_row: usize, stripe: &mut [i16; STRIPE_ROWS * N]) {
    let mut row_bytes = [0u8; N * 2];
    for r in 0..STRIPE_ROWS {
        let row_idx = (start_row + r) as u16;
        let mut hasher = Shake128::default();
        hasher.update(&row_idx.to_le_bytes());
        hasher.update(seed_a);
        let mut xof = hasher.finalize_xof();
        xof.read(&mut row_bytes);
        let dst = &mut stripe[r * N..(r + 1) * N];
        for c in 0..N {
            let v = u16::from_le_bytes([row_bytes[c * 2], row_bytes[c * 2 + 1]]) & Q_MASK;
            dst[c] = v as i16;
        }
    }
}

/// Computes B = A * S + E (mod 2^15) using 4-row matrix stripes and `i16x8` SIMD128 lanes.
/// `s` has shape N x 8 (row-major: each row of 8 i16s fits in one v128).
/// `b` has shape N x 8 (initialized with E).
#[inline(never)]
pub fn mul_add_as_plus_e_simd(
    seed_a: &[u8; 16],
    s: &[i16; N * NBAR],
    b: &mut [i16; N * NBAR],
) {
    let mut stripe = [0i16; STRIPE_ROWS * N];
    let q_mask_v = i16x8_splat(Q_MASK as i16);

    let mut row = 0;
    while row < N {
        gen_a_stripe(seed_a, row, &mut stripe);
        for r in 0..STRIPE_ROWS {
            let a_row = &stripe[r * N..(r + 1) * N];
            let b_ptr = b[(row + r) * NBAR..].as_mut_ptr() as *mut v128;
            unsafe {
                let mut acc = v128_load(b_ptr);
                for k in 0..N {
                    let a_v = i16x8_splat(a_row[k]);
                    let s_v = v128_load(s[k * NBAR..].as_ptr() as *const v128);
                    acc = i16x8_add(acc, i16x8_mul(a_v, s_v));
                }
                v128_store(b_ptr, v128_and(acc, q_mask_v));
            }
        }
        row += STRIPE_ROWS;
    }
}

/// Computes Bp = Sp * A + Ep (mod 2^15) using 4-row matrix stripes and `i16x8` SIMD128 lanes.
/// `sp` has shape 8 x N (row-major), `bp` has shape 8 x N (initialized with Ep).
#[inline(never)]
pub fn mul_add_sa_plus_e_simd(
    seed_a: &[u8; 16],
    sp: &[i16; NBAR * N],
    bp: &mut [i16; NBAR * N],
) {
    let mut stripe = [0i16; STRIPE_ROWS * N];
    let q_mask_v = i16x8_splat(Q_MASK as i16);

    let mut k_base = 0;
    while k_base < N {
        gen_a_stripe(seed_a, k_base, &mut stripe);
        for r in 0..STRIPE_ROWS {
            let a_row = &stripe[r * N..(r + 1) * N];
            let k = k_base + r;
            for m in 0..NBAR {
                let s_v = i16x8_splat(sp[m * N + k]);
                let bp_row = &mut bp[m * N..(m + 1) * N];
                let mut c = 0;
                unsafe {
                    while c < N {
                        let a_ptr = a_row.as_ptr().add(c) as *const v128;
                        let bp_ptr = bp_row.as_mut_ptr().add(c) as *mut v128;
                        let prod = i16x8_mul(s_v, v128_load(a_ptr));
                        let sum = i16x8_add(v128_load(bp_ptr), prod);
                        v128_store(bp_ptr, sum);
                        c += 8;
                    }
                }
            }
        }
        k_base += STRIPE_ROWS;
    }

    for m in 0..NBAR {
        let bp_row = &mut bp[m * N..(m + 1) * N];
        let mut c = 0;
        unsafe {
            while c < N {
                let bp_ptr = bp_row.as_mut_ptr().add(c) as *mut v128;
                v128_store(bp_ptr, v128_and(v128_load(bp_ptr), q_mask_v));
                c += 8;
            }
        }
    }
}

/// Computes out = Sp * B + Epp (8 x 8), using `i16x8` SIMD128 accumulators.
pub fn mul_add_sb_plus_e(
    sp: &[i16; NBAR * N],
    b: &[i16; N * NBAR],
    out: &mut [i16; NBAR * NBAR],
) {
    let q_mask_v = i16x8_splat(Q_MASK as i16);
    for m in 0..NBAR {
        let out_ptr = out[m * NBAR..].as_mut_ptr() as *mut v128;
        unsafe {
            let mut acc = v128_load(out_ptr);
            for k in 0..N {
                let s_v = i16x8_splat(sp[m * N + k]);
                let b_v = v128_load(b[k * NBAR..].as_ptr() as *const v128);
                acc = i16x8_add(acc, i16x8_mul(s_v, b_v));
            }
            v128_store(out_ptr, v128_and(acc, q_mask_v));
        }
    }
}

/// Computes out = C - Bp * S (8 x 8), using `i16x8` SIMD128 accumulators.
pub fn mul_bs_sub(
    c_mat: &[i16; NBAR * NBAR],
    bp: &[i16; NBAR * N],
    s: &[i16; N * NBAR],
    out: &mut [i16; NBAR * NBAR],
) {
    let q_mask_v = i16x8_splat(Q_MASK as i16);
    for m in 0..NBAR {
        let mut prod = i16x8_splat(0);
        unsafe {
            for k in 0..N {
                let bp_v = i16x8_splat(bp[m * N + k]);
                let s_v = v128_load(s[k * NBAR..].as_ptr() as *const v128);
                prod = i16x8_add(prod, i16x8_mul(bp_v, s_v));
            }
            let c_v = v128_load(c_mat[m * NBAR..].as_ptr() as *const v128);
            let diff = v128_and(i16x8_sub(c_v, prod), q_mask_v);
            v128_store(out[m * NBAR..].as_mut_ptr() as *mut v128, diff);
        }
    }
}
