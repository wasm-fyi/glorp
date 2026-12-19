use num_bigint::{BigInt, BigUint, Sign};
use num_traits::Zero;

extern "C" {
    fn bbp_pow_mod_tail(base: i64, exp: i64, modulus: i64) -> i64;
}

/// Independent Machin-like 4-term Takano formula for cross-verifying Chudnovsky:
/// pi/4 = 12*atan(1/49) + 32*atan(1/57) - 5*atan(1/239) + 12*atan(1/110443)
fn atan_inv_scaled(inv_x: u64, scale: &BigUint) -> BigInt {
    let x2 = BigUint::from(inv_x * inv_x);
    let mut term = scale / BigUint::from(inv_x);
    let mut sum = BigInt::from_biguint(Sign::Plus, term.clone());
    let mut k = 1u64;
    let mut sign = -1i32;

    while !term.is_zero() {
        term /= &x2;
        if term.is_zero() {
            break;
        }
        let denom = BigUint::from(2 * k + 1);
        let contrib = &term / &denom;
        if contrib.is_zero() {
            break;
        }
        let c_signed = BigInt::from_biguint(
            if sign < 0 { Sign::Minus } else { Sign::Plus },
            contrib,
        );
        sum += c_signed;
        sign = -sign;
        k += 1;
    }
    sum
}

pub fn compute_pi_machin_takano(digits: usize) -> BigUint {
    let guard = 16usize;
    let ten = BigUint::from(10u32);
    let scale = ten.pow((digits + guard) as u32);

    let t1 = atan_inv_scaled(49, &scale) * 48;
    let t2 = atan_inv_scaled(57, &scale) * 128;
    let t3 = atan_inv_scaled(239, &scale) * 20;
    let t4 = atan_inv_scaled(110_443, &scale) * 48;

    let total: BigInt = t1 + t2 - t3 + t4;
    let (_, mag) = total.into_parts();
    mag / ten.pow(guard as u32)
}

/// BBP series fractional sum S_j(n) for extracting hexadecimal digits of pi at index `n`.
fn bbp_series_sum(n: usize, j: usize) -> f64 {
    let mut sum = 0.0f64;
    for k in 0..=n {
        let r = (8 * k + j) as i64;
        let exp = (n - k) as i64;
        let num = unsafe { bbp_pow_mod_tail(16, exp, r) } as f64;
        sum += num / (r as f64);
        sum -= libm_floor(sum);
    }
    for k in (n + 1)..=(n + 14) {
        let r = (8 * k + j) as f64;
        let exp = (n as i32) - (k as i32);
        let term = pow16_neg(exp) / r;
        sum += term;
        sum -= libm_floor(sum);
    }
    sum
}

#[inline]
fn libm_floor(x: f64) -> f64 {
    let i = x as i64;
    let f = i as f64;
    if f > x { f - 1.0 } else { f }
}

#[inline]
fn pow16_neg(neg_exp: i32) -> f64 {
    let mut p = 1.0f64;
    for _ in 0..(-neg_exp) {
        p *= 1.0 / 16.0;
    }
    p
}

/// Returns the n-th hexadecimal digit (0-based after the hex point) of pi via BBP.
pub fn bbp_hex_digit(n: usize) -> u8 {
    let s1 = bbp_series_sum(n, 1);
    let s4 = bbp_series_sum(n, 4);
    let s5 = bbp_series_sum(n, 5);
    let s6 = bbp_series_sum(n, 6);
    let mut frac = 4.0 * s1 - 2.0 * s4 - s5 - s6;
    frac = frac - libm_floor(frac);
    ((frac * 16.0) as u8) & 0xF
}
