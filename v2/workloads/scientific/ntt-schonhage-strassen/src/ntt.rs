use core::arch::wasm32::*;

/// Goldilocks prime P1 = 2^64 - 2^32 + 1 (primitive root g = 7, 2^32 | P1 - 1)
pub const P1: u64 = 0xFFFF_FFFF_0000_0001;
pub const G1: u64 = 7;

/// Second 64-bit Solinas-NTT prime P2 = 2^64 - 4*2^32 + 1 (primitive root g = 10, 2^32 | P2 - 1)
pub const P2: u64 = 0xFFFF_FFFC_0000_0001;
pub const G2: u64 = 10;

pub trait NttPrime {
    const P: u64;
    const G: u64;

    fn add(a: u64, b: u64) -> u64;
    fn sub(a: u64, b: u64) -> u64;
    fn mul(a: u64, b: u64) -> u64;
    fn reduce_u128(x: u128) -> u64;
}

pub struct Goldilocks;
pub struct SolinasP2;

impl NttPrime for Goldilocks {
    const P: u64 = P1;
    const G: u64 = G1;

    #[inline(always)]
    fn add(a: u64, b: u64) -> u64 {
        let (s, carry) = a.overflowing_add(b);
        let (s2, c2) = s.overflowing_add(if carry { 0xFFFF_FFFF } else { 0 });
        let s3 = if c2 { s2.wrapping_add(0xFFFF_FFFF) } else { s2 };
        if s3 >= P1 { s3 - P1 } else { s3 }
    }

    #[inline(always)]
    fn sub(a: u64, b: u64) -> u64 {
        if a >= b {
            a - b
        } else {
            P1 - (b - a)
        }
    }

    #[inline(always)]
    fn reduce_u128(x: u128) -> u64 {
        // Fast Goldilocks reduction using 2^64 == 2^32 - 1 and 2^96 == -1 (mod P1)
        let lo = x as u64;
        let mid = ((x >> 64) as u64) & 0xFFFF_FFFF;
        let hi = (x >> 96) as u64;

        let (v, borrow) = lo.overflowing_sub(hi);
        let v = if borrow { v.wrapping_sub(0xFFFF_FFFF) } else { v };
        let term = (mid << 32).wrapping_sub(mid);
        let (res, carry) = v.overflowing_add(term);
        let res = if carry { res.wrapping_add(0xFFFF_FFFF) } else { res };
        if res >= P1 { res - P1 } else { res }
    }

    #[inline(always)]
    fn mul(a: u64, b: u64) -> u64 {
        Self::reduce_u128((a as u128) * (b as u128))
    }
}

impl NttPrime for SolinasP2 {
    const P: u64 = P2;
    const G: u64 = G2;

    #[inline(always)]
    fn add(a: u64, b: u64) -> u64 {
        let s = (a as u128) + (b as u128);
        let p = P2 as u128;
        if s >= p { (s - p) as u64 } else { s as u64 }
    }

    #[inline(always)]
    fn sub(a: u64, b: u64) -> u64 {
        if a >= b {
            a - b
        } else {
            P2 - (b - a)
        }
    }

    #[inline(always)]
    fn reduce_u128(x: u128) -> u64 {
        // Using 2^64 == 4*2^32 - 1 (mod P2), fold high 64 bits twice
        let p = P2 as u128;
        let mut r = x;
        for _ in 0..3 {
            let lo = (r as u64) as u128;
            let hi = r >> 64;
            if hi == 0 {
                break;
            }
            r = lo + (hi << 34) - hi;
        }
        while r >= p {
            r -= p;
        }
        r as u64
    }

    #[inline(always)]
    fn mul(a: u64, b: u64) -> u64 {
        Self::reduce_u128((a as u128) * (b as u128))
    }
}

pub fn mod_pow<F: NttPrime>(mut base: u64, mut exp: u64) -> u64 {
    let mut acc = 1u64;
    base %= F::P;
    while exp > 0 {
        if (exp & 1) != 0 {
            acc = F::mul(acc, base);
        }
        exp >>= 1;
        if exp > 0 {
            base = F::mul(base, base);
        }
    }
    acc
}

pub fn bit_reverse_permute(buf: &mut [u64]) {
    let n = buf.len();
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while (j & bit) != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            buf.swap(i, j);
        }
    }
}

/// SIMD128 vectorized unsigned u64x2 less-than via sign-bit flip + i64x2_lt.
#[inline(always)]
unsafe fn u64x2_ult(a: v128, b: v128) -> v128 {
    let sign = u64x2_splat(1u64 << 63);
    i64x2_lt(v128_xor(a, sign), v128_xor(b, sign))
}

/// SIMD128 vectorized pairwise modular addition/subtraction of two u64x2 lanes mod P.
#[inline(always)]
unsafe fn simd_mod_add_sub_pair(u: v128, t: v128, p_vec: v128, pm1_vec: v128) -> (v128, v128) {
    // u + t mod P (inputs < P < 2^64, handle 64-bit unsigned wrap cleanly)
    let raw_sum = u64x2_add(u, t);
    let wrapped_add = u64x2_ult(raw_sum, u); // unsigned overflow beyond 2^64
    let ge_p_add = u64x2_ult(pm1_vec, raw_sum); // raw_sum >= P  <=>  P - 1 < raw_sum
    let need_sub_p = v128_or(wrapped_add, ge_p_add);
    let sum_mod = u64x2_sub(raw_sum, v128_and(p_vec, need_sub_p));

    // u - t mod P
    let raw_diff = u64x2_sub(u, t);
    let borrow = u64x2_ult(u, t);
    let diff_mod = u64x2_add(raw_diff, v128_and(p_vec, borrow));

    (sum_mod, diff_mod)
}

/// Iterative radix-2 Cooley-Tukey Number-Theoretic Transform over 64-bit prime ring F.
pub fn ntt_transform<F: NttPrime>(a: &mut [u64], invert: bool) {
    let n = a.len();
    debug_assert!(n.is_power_of_two());
    bit_reverse_permute(a);

    let p_vec = u64x2_splat(F::P);
    let pm1_vec = u64x2_splat(F::P - 1);
    let mut len = 2usize;
    while len <= n {
        let half = len >> 1;
        let step_exp = (F::P - 1) / (len as u64);
        let mut w_len = mod_pow::<F>(F::G, step_exp);
        if invert {
            w_len = mod_pow::<F>(w_len, F::P - 2);
        }

        if half >= 2 {
            // Precompute twiddle pair table for length-half inner loop and vectorize 2 lanes at a time
            let mut w0 = 1u64;
            let mut w1 = w_len;
            let w_step2 = F::mul(w_len, w_len);

            let mut j = 0usize;
            while j + 1 < half {
                let mut i = 0usize;
                while i < n {
                    let idx_u = i + j;
                    let idx_v = idx_u + half;
                    unsafe {
                        let u = v128_load(a.as_ptr().add(idx_u) as *const v128);
                        let v0 = F::mul(*a.get_unchecked(idx_v), w0);
                        let v1 = F::mul(*a.get_unchecked(idx_v + 1), w1);
                        let t = u64x2(v0, v1);
                        let (sum_v, diff_v) = simd_mod_add_sub_pair(u, t, p_vec, pm1_vec);
                        v128_store(a.as_mut_ptr().add(idx_u) as *mut v128, sum_v);
                        v128_store(a.as_mut_ptr().add(idx_v) as *mut v128, diff_v);
                    }
                    i += len;
                }
                w0 = F::mul(w0, w_step2);
                w1 = F::mul(w1, w_step2);
                j += 2;
            }
        } else {
            // len == 2: w = 1, pure add/sub butterfly
            let mut i = 0usize;
            while i < n {
                let u = a[i];
                let v = a[i + 1];
                a[i] = F::add(u, v);
                a[i + 1] = F::sub(u, v);
                i += 2;
            }
        }
        len <<= 1;
    }

    if invert {
        let inv_n = mod_pow::<F>(n as u64, F::P - 2);
        for x in a.iter_mut() {
            *x = F::mul(*x, inv_n);
        }
    }
}

/// Pointwise Hadamard product in frequency domain.
pub fn pointwise_mul<F: NttPrime>(a: &mut [u64], b: &[u64]) {
    for (x, &y) in a.iter_mut().zip(b.iter()) {
        *x = F::mul(*x, y);
    }
}
