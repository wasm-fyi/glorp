/// Prime finite field GF(p) arithmetic for primes p up to 2^63 - 1.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PrimeField {
    pub p: u64,
}

impl PrimeField {
    #[inline]
    pub const fn new(p: u64) -> Self {
        Self { p }
    }

    #[inline]
    pub fn reduce(&self, x: u64) -> u64 {
        x % self.p
    }

    #[inline]
    pub fn add(&self, a: u64, b: u64) -> u64 {
        let s = (a as u128) + (b as u128);
        let p = self.p as u128;
        if s >= p {
            (s - p) as u64
        } else {
            s as u64
        }
    }

    #[inline]
    pub fn sub(&self, a: u64, b: u64) -> u64 {
        if a >= b {
            a - b
        } else {
            self.p - (b - a)
        }
    }

    #[inline]
    pub fn neg(&self, a: u64) -> u64 {
        if a == 0 {
            0
        } else {
            self.p - a
        }
    }

    #[inline]
    pub fn mul(&self, a: u64, b: u64) -> u64 {
        (((a as u128) * (b as u128)) % (self.p as u128)) as u64
    }

    pub fn pow(&self, mut base: u64, mut exp: u64) -> u64 {
        let mut res = 1u64 % self.p;
        base %= self.p;
        while exp > 0 {
            if (exp & 1) != 0 {
                res = self.mul(res, base);
            }
            exp >>= 1;
            if exp > 0 {
                base = self.mul(base, base);
            }
        }
        res
    }

    /// Multiplicative inverse in GF(p) via iterative extended Euclidean algorithm.
    pub fn inv(&self, a: u64) -> u64 {
        debug_assert!(a % self.p != 0);
        let mut t: i128 = 0;
        let mut new_t: i128 = 1;
        let mut r: i128 = self.p as i128;
        let mut new_r: i128 = (a % self.p) as i128;

        while new_r != 0 {
            let q = r / new_r;
            let tmp_t = t - q * new_t;
            t = new_t;
            new_t = tmp_t;
            let tmp_r = r - q * new_r;
            r = new_r;
            new_r = tmp_r;
        }
        if t < 0 {
            t += self.p as i128;
        }
        t as u64
    }
}
