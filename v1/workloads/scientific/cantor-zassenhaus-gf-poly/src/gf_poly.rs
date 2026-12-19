use crate::gf_field::PrimeField;
use smallvec::SmallVec;

/// Polynomial over GF(p), stored in ascending degree order: c[0] + c[1]*x + ... + c[d]*x^d.
/// Invariant: no trailing zero coefficients (zero polynomial has empty `coeffs`).
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct GfPoly {
    pub coeffs: SmallVec<[u64; 24]>,
}

impl GfPoly {
    #[inline]
    pub fn zero() -> Self {
        Self {
            coeffs: SmallVec::new(),
        }
    }

    #[inline]
    pub fn one() -> Self {
        let mut coeffs = SmallVec::new();
        coeffs.push(1);
        Self { coeffs }
    }

    #[inline]
    pub fn x(f: PrimeField) -> Self {
        let mut coeffs = SmallVec::new();
        coeffs.push(0);
        coeffs.push(1 % f.p);
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    pub fn from_slice(f: PrimeField, slice: &[u64]) -> Self {
        let mut coeffs = SmallVec::with_capacity(slice.len());
        for &c in slice {
            coeffs.push(f.reduce(c));
        }
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    #[inline]
    pub fn trim(&mut self) {
        while matches!(self.coeffs.last(), Some(&0)) {
            self.coeffs.pop();
        }
    }

    #[inline]
    pub fn is_zero(&self) -> bool {
        self.coeffs.is_empty()
    }

    #[inline]
    pub fn is_one(&self) -> bool {
        self.coeffs.len() == 1 && self.coeffs[0] == 1
    }

    #[inline]
    pub fn deg(&self) -> isize {
        (self.coeffs.len() as isize) - 1
    }

    #[inline]
    pub fn leading_coeff(&self) -> u64 {
        self.coeffs.last().copied().unwrap_or(0)
    }

    pub fn monic(&self, f: PrimeField) -> Self {
        if self.is_zero() {
            return self.clone();
        }
        let lc = self.leading_coeff();
        if lc == 1 {
            return self.clone();
        }
        let inv_lc = f.inv(lc);
        self.scale(f, inv_lc)
    }

    pub fn scale(&self, f: PrimeField, k: u64) -> Self {
        let k = f.reduce(k);
        if k == 0 || self.is_zero() {
            return Self::zero();
        }
        let mut coeffs = SmallVec::with_capacity(self.coeffs.len());
        for &c in &self.coeffs {
            coeffs.push(f.mul(c, k));
        }
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    pub fn add(&self, f: PrimeField, rhs: &Self) -> Self {
        let len = self.coeffs.len().max(rhs.coeffs.len());
        let mut coeffs = SmallVec::with_capacity(len);
        for i in 0..len {
            let a = self.coeffs.get(i).copied().unwrap_or(0);
            let b = rhs.coeffs.get(i).copied().unwrap_or(0);
            coeffs.push(f.add(a, b));
        }
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    pub fn sub(&self, f: PrimeField, rhs: &Self) -> Self {
        let len = self.coeffs.len().max(rhs.coeffs.len());
        let mut coeffs = SmallVec::with_capacity(len);
        for i in 0..len {
            let a = self.coeffs.get(i).copied().unwrap_or(0);
            let b = rhs.coeffs.get(i).copied().unwrap_or(0);
            coeffs.push(f.sub(a, b));
        }
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    pub fn mul(&self, f: PrimeField, rhs: &Self) -> Self {
        if self.is_zero() || rhs.is_zero() {
            return Self::zero();
        }
        let n = self.coeffs.len();
        let m = rhs.coeffs.len();
        if n < 24 || m < 24 {
            let mut out: SmallVec<[u64; 24]> = SmallVec::from_elem(0u64, n + m - 1);
            for (i, &a) in self.coeffs.iter().enumerate() {
                if a == 0 {
                    continue;
                }
                for (j, &b) in rhs.coeffs.iter().enumerate() {
                    if b != 0 {
                        let prod = f.mul(a, b);
                        out[i + j] = f.add(out[i + j], prod);
                    }
                }
            }
            let mut p = Self { coeffs: out };
            p.trim();
            return p;
        }
        // Karatsuba split for larger polynomials
        let split = n.min(m) / 2;
        let a0 = Self::from_slice(f, &self.coeffs[..split]);
        let a1 = Self::from_slice(f, &self.coeffs[split..]);
        let b0 = Self::from_slice(f, &rhs.coeffs[..split]);
        let b1 = Self::from_slice(f, &rhs.coeffs[split..]);

        let z0 = a0.mul(f, &b0);
        let z2 = a1.mul(f, &b1);
        let a_sum = a0.add(f, &a1);
        let b_sum = b0.add(f, &b1);
        let z1 = a_sum.mul(f, &b_sum).sub(f, &z0).sub(f, &z2);

        let mut out: SmallVec<[u64; 24]> = SmallVec::from_elem(0u64, n + m - 1);
        for (i, &v) in z0.coeffs.iter().enumerate() {
            out[i] = f.add(out[i], v);
        }
        for (i, &v) in z1.coeffs.iter().enumerate() {
            out[i + split] = f.add(out[i + split], v);
        }
        for (i, &v) in z2.coeffs.iter().enumerate() {
            out[i + 2 * split] = f.add(out[i + 2 * split], v);
        }
        let mut p = Self { coeffs: out };
        p.trim();
        p
    }

    pub fn div_rem(&self, f: PrimeField, divisor: &Self) -> (Self, Self) {
        assert!(!divisor.is_zero(), "division by zero polynomial");
        if self.deg() < divisor.deg() {
            return (Self::zero(), self.clone());
        }
        let d_deg = divisor.coeffs.len() - 1;
        let inv_lc = f.inv(divisor.coeffs[d_deg]);
        let mut rem = self.coeffs.clone();
        let q_len = self.coeffs.len() - d_deg;
        let mut q: SmallVec<[u64; 24]> = SmallVec::from_elem(0u64, q_len);

        for k in (d_deg..self.coeffs.len()).rev() {
            let coeff = rem[k];
            if coeff == 0 {
                continue;
            }
            let factor = f.mul(coeff, inv_lc);
            let shift = k - d_deg;
            q[shift] = factor;
            for j in 0..=d_deg {
                let sub_val = f.mul(factor, divisor.coeffs[j]);
                rem[shift + j] = f.sub(rem[shift + j], sub_val);
            }
        }

        let mut quo = Self { coeffs: q };
        quo.trim();
        let mut r = Self { coeffs: rem };
        r.trim();
        (quo, r)
    }

    #[inline]
    pub fn rem(&self, f: PrimeField, modulus: &Self) -> Self {
        self.div_rem(f, modulus).1
    }

    #[inline]
    pub fn mul_mod(&self, f: PrimeField, rhs: &Self, modulus: &Self) -> Self {
        self.mul(f, rhs).rem(f, modulus)
    }

    pub fn gcd(f: PrimeField, a: &Self, b: &Self) -> Self {
        let mut x = a.clone();
        let mut y = b.clone();
        while !y.is_zero() {
            let r = x.rem(f, &y);
            x = y;
            y = r;
        }
        x.monic(f)
    }

    pub fn derivative(&self, f: PrimeField) -> Self {
        if self.coeffs.len() <= 1 {
            return Self::zero();
        }
        let mut coeffs = SmallVec::with_capacity(self.coeffs.len() - 1);
        for (i, &c) in self.coeffs.iter().enumerate().skip(1) {
            let mult = f.reduce(i as u64);
            coeffs.push(f.mul(c, mult));
        }
        let mut p = Self { coeffs };
        p.trim();
        p
    }

    /// Extract f^(1/p) assuming f' == 0 (all non-zero exponents are multiples of p).
    pub fn pth_root(&self, f: PrimeField) -> Self {
        let p = f.p as usize;
        let mut coeffs = SmallVec::new();
        let mut idx = 0usize;
        while idx < self.coeffs.len() {
            coeffs.push(self.coeffs[idx]);
            idx += p;
        }
        let mut res = Self { coeffs };
        res.trim();
        res
    }

    /// Compute base^exp mod modulus via binary exponentiation.
    pub fn pow_mod(&self, f: PrimeField, mut exp: u64, modulus: &Self) -> Self {
        let mut res = Self::one().rem(f, modulus);
        let mut base = self.rem(f, modulus);
        while exp > 0 {
            if (exp & 1) != 0 {
                res = res.mul_mod(f, &base, modulus);
            }
            exp >>= 1;
            if exp > 0 {
                base = base.mul_mod(f, &base, modulus);
            }
        }
        res
    }

    /// Modular composition: evaluate g(h(x)) mod modulus using Horner's rule.
    pub fn compose_mod(f: PrimeField, g: &Self, h: &Self, modulus: &Self) -> Self {
        if g.is_zero() {
            return Self::zero();
        }
        let mut acc = Self::zero();
        for &c in g.coeffs.iter().rev() {
            acc = acc.mul_mod(f, h, modulus);
            if c != 0 {
                let c_poly = Self::from_slice(f, &[c]);
                acc = acc.add(f, &c_poly);
            }
        }
        acc.rem(f, modulus)
    }

    /// Compute norm_Frobenius(u, xp, d, modulus) = prod_{k=0}^{d-1} u^(p^k) mod modulus,
    /// where xp = x^p mod modulus, so u -> u(xp) mod modulus applies the Frobenius map!
    pub fn frobenius_norm_mod(
        f: PrimeField,
        u: &Self,
        xp: &Self,
        d: usize,
        modulus: &Self,
    ) -> Self {
        let mut cur = u.clone();
        let mut prod = cur.clone();
        for _ in 1..d {
            cur = Self::compose_mod(f, &cur, xp, modulus);
            prod = prod.mul_mod(f, &cur, modulus);
        }
        prod
    }
}
