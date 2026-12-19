use num_bigint::{BigInt, BigUint, Sign};
use num_traits::{One, Zero};

const C3_OVER_24: u64 = 10_939_058_860_032_000; // 640320^3 / 24

pub struct BsplitTriple {
    pub p: BigUint,
    pub q: BigUint,
    pub t: BigInt,
}

/// Binary-splitting Chudnovsky hypergeometric recursion over term range [a, b).
pub fn chudnovsky_bsplit(a: u64, b: u64) -> BsplitTriple {
    if b - a == 1 {
        if a == 0 {
            return BsplitTriple {
                p: BigUint::one(),
                q: BigUint::one(),
                t: BigInt::from(13_591_409u64),
            };
        }
        // P(a-1, a) = (6a - 5)(2a - 1)(6a - 1)
        let f1 = BigUint::from(6 * a - 5);
        let f2 = BigUint::from(2 * a - 1);
        let f3 = BigUint::from(6 * a - 1);
        let p = &f1 * &f2 * &f3;

        // Q(a-1, a) = a^3 * (640320^3 / 24)
        let ba = BigUint::from(a);
        let q = (&ba * &ba * &ba) * BigUint::from(C3_OVER_24);

        // T(a-1, a) = (-1)^a * P * (13591409 + 545140134 * a)
        let lin = BigUint::from(13_591_409u64 + 545_140_134u64 * a);
        let mag = &p * &lin;
        let sign = if (a & 1) == 1 { Sign::Minus } else { Sign::Plus };
        let t = BigInt::from_biguint(sign, mag);
        return BsplitTriple { p, q, t };
    }

    let m = a + (b - a) / 2;
    let left = chudnovsky_bsplit(a, m);
    let right = chudnovsky_bsplit(m, b);

    let p = &left.p * &right.p;
    let q = &left.q * &right.q;
    let t = left.t * BigInt::from_biguint(Sign::Plus, right.q)
        + BigInt::from_biguint(Sign::Plus, left.p) * right.t;

    BsplitTriple { p, q, t }
}

/// Computes floor(sqrt(n)) via bit-length seeded Newton-Raphson iteration.
pub fn isqrt_newton(n: &BigUint) -> BigUint {
    if n.is_zero() || n.is_one() {
        return n.clone();
    }
    let bits = n.bits();
    let mut x = BigUint::one() << ((bits + 1) / 2);
    loop {
        let q = n / &x;
        let next = (&x + &q) >> 1usize;
        if next >= x {
            return x;
        }
        x = next;
    }
}

/// Computes floor(pi * 10^digits) using binary-splitting Chudnovsky + Newton sqrt.
pub fn compute_pi_chudnovsky(digits: usize) -> BigUint {
    let guard = 24usize;
    let total_digits = digits + guard;
    // Each Chudnovsky term adds log10(53360 * 640320) ~= 14.18164746 digits
    let n_terms = ((total_digits as f64) / 14.181647) as u64 + 2;

    let triple = chudnovsky_bsplit(0, n_terms);
    let (_, t_mag) = triple.t.into_parts();

    // Scale = 10^(total_digits)
    let ten = BigUint::from(10u32);
    let scale = ten.pow(total_digits as u32);
    let radicand = BigUint::from(10_005u32) * &scale * &scale;
    let sqrt_10005 = isqrt_newton(&radicand);

    // Exact Newton-sqrt bracket invariant: s^2 <= radicand < (s + 1)^2
    let s2 = &sqrt_10005 * &sqrt_10005;
    let s1 = &sqrt_10005 + BigUint::one();
    let s1_2 = &s1 * &s1;
    assert!(s2 <= radicand && radicand < s1_2);

    let numer = triple.q * BigUint::from(426_880u32) * sqrt_10005;
    let pi_guarded = numer / t_mag;
    let guard_pow = ten.pow(guard as u32);
    pi_guarded / guard_pow
}
