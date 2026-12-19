use core::arch::wasm32::*;

/// BN254 scalar field F_r in 4x64-bit Montgomery representation (R = 2^256 mod r).
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(align(16))]
pub struct Fr(pub [u64; 4]);

pub const MODULUS: [u64; 4] = [
    0x43e1f593f0000001,
    0x2833e84879b97091,
    0xb85045b68181585d,
    0x30644e72e131a029,
];

pub const R_ONE: Fr = Fr([
    0xac96341c4ffffffb,
    0x36fc76959f60cd29,
    0x666ea36f7879462e,
    0x0e0a77c19a07df2f,
]);

pub const R2: Fr = Fr([
    0x1bb8e645ae216da7,
    0x53fe3ab1e35c59e3,
    0x8c49833d53bb8085,
    0x0216d0b17f4e44a5,
]);

const INV: u64 = 0xc2e1f593efffffff;

impl Fr {
    pub const ZERO: Fr = Fr([0, 0, 0, 0]);

    #[inline]
    pub fn from_u64(v: u64) -> Self {
        Self::mul(Fr([v, 0, 0, 0]), R2)
    }

    #[inline]
    pub fn from_raw_le(limbs: [u64; 4]) -> Self {
        let mut x = Fr(limbs);
        x.0[3] &= 0x1fff_ffff_ffff_ffff; // < 2^253 < MODULUS
        Self::mul(x, R2)
    }

    #[inline]
    pub fn into_raw(self) -> [u64; 4] {
        Self::mul(self, Fr([1, 0, 0, 0])).0
    }

    #[inline]
    pub fn simd_eq(self, other: Self) -> bool {
        unsafe {
            let a0 = v128_load(self.0.as_ptr() as *const v128);
            let a1 = v128_load(self.0.as_ptr().add(2) as *const v128);
            let b0 = v128_load(other.0.as_ptr() as *const v128);
            let b1 = v128_load(other.0.as_ptr().add(2) as *const v128);
            let d = v128_or(v128_xor(a0, b0), v128_xor(a1, b1));
            !v128_any_true(d)
        }
    }

    #[inline]
    fn gte_modulus(a: &[u64; 4]) -> bool {
        for i in (0..4).rev() {
            if a[i] > MODULUS[i] {
                return true;
            }
            if a[i] < MODULUS[i] {
                return false;
            }
        }
        true
    }

    #[inline]
    fn sub_modulus(a: &mut [u64; 4]) {
        let mut borrow: u128 = 0;
        for i in 0..4 {
            let diff = (a[i] as u128).wrapping_sub(MODULUS[i] as u128).wrapping_sub(borrow);
            a[i] = diff as u64;
            borrow = (diff >> 127) & 1;
        }
    }

    #[inline]
    pub fn add(self, rhs: Self) -> Self {
        let mut out = [0u64; 4];
        let mut carry: u128 = 0;
        for i in 0..4 {
            let s = (self.0[i] as u128) + (rhs.0[i] as u128) + carry;
            out[i] = s as u64;
            carry = s >> 64;
        }
        if carry != 0 || Self::gte_modulus(&out) {
            Self::sub_modulus(&mut out);
        }
        Fr(out)
    }

    #[inline]
    pub fn double(self) -> Self {
        self.add(self)
    }

    #[inline]
    pub fn sub(self, rhs: Self) -> Self {
        let mut out = [0u64; 4];
        let mut borrow: u128 = 0;
        for i in 0..4 {
            let d = (self.0[i] as u128).wrapping_sub(rhs.0[i] as u128).wrapping_sub(borrow);
            out[i] = d as u64;
            borrow = (d >> 127) & 1;
        }
        if borrow != 0 {
            let mut carry: u128 = 0;
            for i in 0..4 {
                let s = (out[i] as u128) + (MODULUS[i] as u128) + carry;
                out[i] = s as u64;
                carry = s >> 64;
            }
        }
        Fr(out)
    }

    /// 4-limb CIOS Montgomery multiplication over BN254 F_r.
    #[inline]
    pub fn mul(self, rhs: Self) -> Self {
        let a = &self.0;
        let b = &rhs.0;
        let mut t = [0u64; 5];

        for i in 0..4 {
            let mut carry: u128 = 0;
            for j in 0..4 {
                let p = (a[i] as u128) * (b[j] as u128) + (t[j] as u128) + carry;
                t[j] = p as u64;
                carry = p >> 64;
            }
            let s = (t[4] as u128) + carry;
            t[4] = s as u64;

            let m = t[0].wrapping_mul(INV);
            let p0 = (m as u128) * (MODULUS[0] as u128) + (t[0] as u128);
            let mut c2 = p0 >> 64;
            for j in 1..4 {
                let p = (m as u128) * (MODULUS[j] as u128) + (t[j] as u128) + c2;
                t[j - 1] = p as u64;
                c2 = p >> 64;
            }
            let top = (t[4] as u128) + c2;
            t[3] = top as u64;
            t[4] = (top >> 64) as u64;
        }

        let mut out = [t[0], t[1], t[2], t[3]];
        if t[4] != 0 || Self::gte_modulus(&out) {
            Self::sub_modulus(&mut out);
        }
        Fr(out)
    }

    #[inline]
    pub fn sq(self) -> Self {
        Self::mul(self, self)
    }

    /// Poseidon2 BN254 S-box: x^5
    #[inline]
    pub fn pow5(self) -> Self {
        let x2 = self.sq();
        let x4 = x2.sq();
        x4.mul(self)
    }

    /// SIMD 2-lane XOR fold of raw limbs for fast deterministic checksum mixing.
    #[inline]
    pub fn simd_fold(self) -> u64 {
        let raw = self.into_raw();
        unsafe {
            let v0 = v128_load(raw.as_ptr() as *const v128);
            let v1 = v128_load(raw.as_ptr().add(2) as *const v128);
            let mixed = u64x2_add(v0, v1);
            let xor = v128_xor(v0, mixed);
            u64x2_extract_lane::<0>(xor) ^ u64x2_extract_lane::<1>(xor)
        }
    }
}
