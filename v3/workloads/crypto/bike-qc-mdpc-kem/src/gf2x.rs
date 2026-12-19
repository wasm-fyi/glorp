use crate::params::{D_WEIGHT, R_BITS, R_BYTES, R_WORDS, TOP_WORD_MASK};

#[derive(Clone)]
pub struct Poly {
    pub w: [u64; R_WORDS],
}

impl Poly {
    pub const fn zero() -> Self {
        Self { w: [0u64; R_WORDS] }
    }

    pub fn one() -> Self {
        let mut p = Self::zero();
        p.w[0] = 1;
        p
    }

    #[inline]
    pub fn get_bit(&self, idx: usize) -> u8 {
        ((self.w[idx >> 6] >> (idx & 63)) & 1) as u8
    }

    #[inline]
    pub fn set_bit(&mut self, idx: usize) {
        self.w[idx >> 6] |= 1u64 << (idx & 63);
    }

    pub fn weight(&self) -> usize {
        let mut acc = 0usize;
        for i in 0..R_WORDS {
            acc += self.w[i].count_ones() as usize;
        }
        acc
    }

    pub fn add(&self, rhs: &Self) -> Self {
        let mut out = Self::zero();
        for i in 0..R_WORDS {
            out.w[i] = self.w[i] ^ rhs.w[i];
        }
        out
    }

    pub fn add_assign(&mut self, rhs: &Self) {
        for i in 0..R_WORDS {
            self.w[i] ^= rhs.w[i];
        }
    }

    pub fn to_bytes(&self, out: &mut [u8; R_BYTES]) {
        for i in 0..R_BYTES {
            let word = self.w[i >> 3];
            out[i] = ((word >> ((i & 7) * 8)) & 0xFF) as u8;
        }
    }

    pub fn from_sparse(indices: &[u16; D_WEIGHT]) -> Self {
        let mut p = Self::zero();
        for &idx in indices {
            p.set_bit(idx as usize);
        }
        p
    }

    /// Dense cyclic multiplication in GF(2)[x] / (x^R - 1) using 4-bit comb tables.
    pub fn mul(&self, rhs: &Self) -> Self {
        // Precompute shifted versions of rhs for shifts 0..4 and 4-bit comb table [16][R_WORDS+1]
        let mut b_shift = [[0u64; R_WORDS + 1]; 4];
        for i in 0..R_WORDS {
            b_shift[0][i] = rhs.w[i];
        }
        for s in 1..4 {
            let mut carry = 0u64;
            for i in 0..R_WORDS {
                let cur = rhs.w[i];
                b_shift[s][i] = (cur << s) | carry;
                carry = cur >> (64 - s);
            }
            b_shift[s][R_WORDS] = carry;
        }

        let mut comb = [[0u64; R_WORDS + 1]; 16];
        for mask in 1..16usize {
            let lsb = mask.trailing_zeros() as usize;
            let prev = mask ^ (1 << lsb);
            for i in 0..=R_WORDS {
                comb[mask][i] = comb[prev][i] ^ b_shift[lsb][i];
            }
        }

        let mut prod = [0u64; R_WORDS * 2 + 2];
        for wi in 0..R_WORDS {
            let mut v = self.w[wi];
            if v == 0 {
                continue;
            }
            // Process 16 nibbles (4 bits each)
            for nib in 0..16 {
                let m = (v & 0xF) as usize;
                v >>= 4;
                if m == 0 {
                    continue;
                }
                let bit_shift = nib * 4;
                let row = &comb[m];
                if bit_shift == 0 {
                    for j in 0..=R_WORDS {
                        prod[wi + j] ^= row[j];
                    }
                } else {
                    let rshift = 64 - bit_shift;
                    let mut carry = 0u64;
                    for j in 0..=R_WORDS {
                        let word = row[j];
                        prod[wi + j] ^= (word << bit_shift) | carry;
                        carry = word >> rshift;
                    }
                    prod[wi + R_WORDS + 1] ^= carry;
                }
            }
        }

        reduce_mod_xr_minus_1(&prod)
    }

    /// Computes self^(2^k) mod (x^R - 1) as exact bit permutation: bit i -> (i * 2^k) mod R.
    pub fn square_pow2(&self, k: usize) -> Self {
        let mut mul_factor = 1usize;
        let mut base = 2usize % R_BITS;
        let mut e = k;
        while e > 0 {
            if (e & 1) != 0 {
                mul_factor = (mul_factor * base) % R_BITS;
            }
            base = (base * base) % R_BITS;
            e >>= 1;
        }

        let mut out = Self::zero();
        for wi in 0..R_WORDS {
            let mut w = self.w[wi];
            if w == 0 {
                continue;
            }
            let base_bit = wi * 64;
            while w != 0 {
                let tz = w.trailing_zeros() as usize;
                w &= w - 1;
                let src = base_bit + tz;
                if src < R_BITS {
                    let dst = (src * mul_factor) % R_BITS;
                    out.w[dst >> 6] |= 1u64 << (dst & 63);
                }
            }
        }
        out
    }

    /// Itoh-Tsujii modular inverse in GF(2)[x] / (x^R - 1): a^(2^(R-1) - 2).
    pub fn invert_itoh_tsujii(&self) -> Self {
        // R - 2 = 12321 = 8192 + 4096 + 32 + 1
        let f1 = self.clone();
        let f2 = f1.square_pow2(1).mul(&f1);
        let f4 = f2.square_pow2(2).mul(&f2);
        let f8 = f4.square_pow2(4).mul(&f4);
        let f16 = f8.square_pow2(8).mul(&f8);
        let f32 = f16.square_pow2(16).mul(&f16);
        let f33 = f32.square_pow2(1).mul(&f1);

        let f64 = f32.square_pow2(32).mul(&f32);
        let f128 = f64.square_pow2(64).mul(&f64);
        let f256 = f128.square_pow2(128).mul(&f128);
        let f512 = f256.square_pow2(256).mul(&f256);
        let f1024 = f512.square_pow2(512).mul(&f512);
        let f2048 = f1024.square_pow2(1024).mul(&f1024);
        let f4096 = f2048.square_pow2(2048).mul(&f2048);

        let f4129 = f4096.square_pow2(33).mul(&f33);
        let f8192 = f4096.square_pow2(4096).mul(&f4096);
        let f12321 = f8192.square_pow2(4129).mul(&f4129);
        f12321.square_pow2(1)
    }
}

/// Reduce degree < 2*R polynomial modulo (x^12323 - 1).
fn reduce_mod_xr_minus_1(prod: &[u64]) -> Poly {
    // R_BITS = 192 * 64 + 35.
    // Upper bits start at bit 12323 = word 192, bit 35.
    let mut out = Poly::zero();
    for i in 0..(R_WORDS - 1) {
        out.w[i] = prod[i];
    }
    out.w[R_WORDS - 1] = prod[R_WORDS - 1] & TOP_WORD_MASK;

    // Extract bits [R_BITS .. 2*R_BITS) shifted down by R_BITS = 192*64 + 35
    for i in 0..R_WORDS {
        let lo = prod[192 + i] >> 35;
        let hi = if 192 + i + 1 < prod.len() {
            prod[192 + i + 1] << (64 - 35)
        } else {
            0
        };
        out.w[i] ^= lo | hi;
    }
    out.w[R_WORDS - 1] &= TOP_WORD_MASK;
    out
}

/// Sparse-cyclic multiplication: computes (v * sparse) mod (x^R - 1).
pub fn sparse_mul_dense(v: &Poly, sparse: &[u16; D_WEIGHT]) -> Poly {
    let mut prod = [0u64; R_WORDS * 2];
    for &pos_u16 in sparse {
        let s = pos_u16 as usize;
        let ws = s >> 6;
        let bs = s & 63;
        if bs == 0 {
            for i in 0..R_WORDS {
                prod[i + ws] ^= v.w[i];
            }
        } else {
            let rbs = 64 - bs;
            let mut carry = 0u64;
            for i in 0..R_WORDS {
                let word = v.w[i];
                prod[i + ws] ^= (word << bs) | carry;
                carry = word >> rbs;
            }
            prod[R_WORDS + ws] ^= carry;
        }
    }
    reduce_mod_xr_minus_1(&prod)
}
