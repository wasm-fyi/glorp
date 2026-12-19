// 256-bit unsigned & two's-complement signed integer arithmetic (little-endian [u64; 4])

#[derive(Clone, Copy, PartialEq, Eq, Default)]
pub struct U256(pub [u64; 4]);

impl U256 {
    pub const ZERO: Self = Self([0, 0, 0, 0]);
    pub const ONE: Self = Self([1, 0, 0, 0]);
    pub const MAX: Self = Self([u64::MAX; 4]);

    #[inline(always)]
    pub const fn from_u64(v: u64) -> Self {
        Self([v, 0, 0, 0])
    }

    #[inline(always)]
    pub fn is_zero(&self) -> bool {
        (self.0[0] | self.0[1] | self.0[2] | self.0[3]) == 0
    }

    #[inline(always)]
    pub fn is_neg(&self) -> bool {
        (self.0[3] >> 63) != 0
    }

    pub fn from_be_bytes(b: &[u8; 32]) -> Self {
        let l3 = u64::from_be_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]]);
        let l2 = u64::from_be_bytes([b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]]);
        let l1 = u64::from_be_bytes([b[16], b[17], b[18], b[19], b[20], b[21], b[22], b[23]]);
        let l0 = u64::from_be_bytes([b[24], b[25], b[26], b[27], b[28], b[29], b[30], b[31]]);
        Self([l0, l1, l2, l3])
    }

    pub fn from_be_slice(slice: &[u8]) -> Self {
        let mut buf = [0u8; 32];
        let len = slice.len().min(32);
        buf[32 - len..].copy_from_slice(&slice[slice.len() - len..]);
        Self::from_be_bytes(&buf)
    }

    pub fn to_be_bytes(&self) -> [u8; 32] {
        let mut out = [0u8; 32];
        out[0..8].copy_from_slice(&self.0[3].to_be_bytes());
        out[8..16].copy_from_slice(&self.0[2].to_be_bytes());
        out[16..24].copy_from_slice(&self.0[1].to_be_bytes());
        out[24..32].copy_from_slice(&self.0[0].to_be_bytes());
        out
    }

    pub fn as_usize_sat(&self) -> usize {
        if self.0[1] != 0 || self.0[2] != 0 || self.0[3] != 0 || self.0[0] > usize::MAX as u64 {
            usize::MAX
        } else {
            self.0[0] as usize
        }
    }

    pub fn bit_len(&self) -> u32 {
        for i in (0..4).rev() {
            if self.0[i] != 0 {
                return (i as u32) * 64 + (64 - self.0[i].leading_zeros());
            }
        }
        0
    }

    pub fn byte_len(&self) -> u64 {
        let bits = self.bit_len();
        ((bits + 7) / 8) as u64
    }

    pub fn bit(&self, idx: u32) -> bool {
        if idx >= 256 {
            return false;
        }
        let limb = (idx / 64) as usize;
        let off = idx % 64;
        ((self.0[limb] >> off) & 1) != 0
    }

    pub fn wrapping_add(&self, rhs: &Self) -> Self {
        let mut out = [0u64; 4];
        let mut carry = 0u128;
        for i in 0..4 {
            let sum = self.0[i] as u128 + rhs.0[i] as u128 + carry;
            out[i] = sum as u64;
            carry = sum >> 64;
        }
        Self(out)
    }

    pub fn wrapping_sub(&self, rhs: &Self) -> Self {
        let mut out = [0u64; 4];
        let mut borrow = 0i128;
        for i in 0..4 {
            let diff = self.0[i] as i128 - rhs.0[i] as i128 - borrow;
            if diff < 0 {
                out[i] = (diff + (1i128 << 64)) as u64;
                borrow = 1;
            } else {
                out[i] = diff as u64;
                borrow = 0;
            }
        }
        Self(out)
    }

    pub fn wrapping_neg(&self) -> Self {
        self.bitnot().wrapping_add(&Self::ONE)
    }

    pub fn bitnot(&self) -> Self {
        Self([!self.0[0], !self.0[1], !self.0[2], !self.0[3]])
    }

    pub fn bitand(&self, rhs: &Self) -> Self {
        Self([
            self.0[0] & rhs.0[0],
            self.0[1] & rhs.0[1],
            self.0[2] & rhs.0[2],
            self.0[3] & rhs.0[3],
        ])
    }

    pub fn bitor(&self, rhs: &Self) -> Self {
        Self([
            self.0[0] | rhs.0[0],
            self.0[1] | rhs.0[1],
            self.0[2] | rhs.0[2],
            self.0[3] | rhs.0[3],
        ])
    }

    pub fn bitxor(&self, rhs: &Self) -> Self {
        Self([
            self.0[0] ^ rhs.0[0],
            self.0[1] ^ rhs.0[1],
            self.0[2] ^ rhs.0[2],
            self.0[3] ^ rhs.0[3],
        ])
    }

    pub fn cmp_u(&self, rhs: &Self) -> core::cmp::Ordering {
        for i in (0..4).rev() {
            if self.0[i] < rhs.0[i] {
                return core::cmp::Ordering::Less;
            }
            if self.0[i] > rhs.0[i] {
                return core::cmp::Ordering::Greater;
            }
        }
        core::cmp::Ordering::Equal
    }

    pub fn slt(&self, rhs: &Self) -> bool {
        match (self.is_neg(), rhs.is_neg()) {
            (true, false) => true,
            (false, true) => false,
            _ => self.cmp_u(rhs) == core::cmp::Ordering::Less,
        }
    }

    pub fn sgt(&self, rhs: &Self) -> bool {
        rhs.slt(self)
    }

    pub fn shl(&self, shift: u32) -> Self {
        if shift >= 256 {
            return Self::ZERO;
        }
        if shift == 0 {
            return *self;
        }
        let limb_shift = (shift / 64) as usize;
        let bit_shift = shift % 64;
        let mut out = [0u64; 4];
        for i in limb_shift..4 {
            out[i] = self.0[i - limb_shift] << bit_shift;
            if bit_shift > 0 && i > limb_shift {
                out[i] |= self.0[i - limb_shift - 1] >> (64 - bit_shift);
            }
        }
        Self(out)
    }

    pub fn shr(&self, shift: u32) -> Self {
        if shift >= 256 {
            return Self::ZERO;
        }
        if shift == 0 {
            return *self;
        }
        let limb_shift = (shift / 64) as usize;
        let bit_shift = shift % 64;
        let mut out = [0u64; 4];
        for i in 0..(4 - limb_shift) {
            out[i] = self.0[i + limb_shift] >> bit_shift;
            if bit_shift > 0 && i + limb_shift + 1 < 4 {
                out[i] |= self.0[i + limb_shift + 1] << (64 - bit_shift);
            }
        }
        Self(out)
    }

    pub fn sar(&self, shift: u32) -> Self {
        let neg = self.is_neg();
        if shift >= 256 {
            return if neg { Self::MAX } else { Self::ZERO };
        }
        if shift == 0 {
            return *self;
        }
        let mut out = self.shr(shift);
        if neg {
            let fill = Self::MAX.shl(256 - shift);
            out = out.bitor(&fill);
        }
        out
    }

    pub fn wrapping_mul(&self, rhs: &Self) -> Self {
        let mut out = [0u64; 4];
        for i in 0..4 {
            let mut carry = 0u128;
            for j in 0..(4 - i) {
                let prod = (self.0[i] as u128) * (rhs.0[j] as u128)
                    + (out[i + j] as u128)
                    + carry;
                out[i + j] = prod as u64;
                carry = prod >> 64;
            }
        }
        Self(out)
    }

    pub fn div_rem(&self, rhs: &Self) -> (Self, Self) {
        if rhs.is_zero() {
            return (Self::ZERO, Self::ZERO);
        }
        if self.cmp_u(rhs) == core::cmp::Ordering::Less {
            return (Self::ZERO, *self);
        }
        let mut q = Self::ZERO;
        let mut r = Self::ZERO;
        let top_bit = self.bit_len();
        for bit_idx in (0..top_bit).rev() {
            r = r.shl(1);
            if self.bit(bit_idx) {
                r.0[0] |= 1;
            }
            if r.cmp_u(rhs) != core::cmp::Ordering::Less {
                r = r.wrapping_sub(rhs);
                q.0[(bit_idx / 64) as usize] |= 1u64 << (bit_idx % 64);
            }
        }
        (q, r)
    }

    pub fn sdiv(&self, rhs: &Self) -> Self {
        if rhs.is_zero() {
            return Self::ZERO;
        }
        let min_i256 = Self([0, 0, 0, 1u64 << 63]);
        if *self == min_i256 && *rhs == Self::MAX {
            return min_i256;
        }
        let neg_a = self.is_neg();
        let neg_b = rhs.is_neg();
        let a = if neg_a { self.wrapping_neg() } else { *self };
        let b = if neg_b { rhs.wrapping_neg() } else { *rhs };
        let (q, _) = a.div_rem(&b);
        if neg_a ^ neg_b {
            q.wrapping_neg()
        } else {
            q
        }
    }

    pub fn smod(&self, rhs: &Self) -> Self {
        if rhs.is_zero() {
            return Self::ZERO;
        }
        let neg_a = self.is_neg();
        let a = if neg_a { self.wrapping_neg() } else { *self };
        let b = if rhs.is_neg() { rhs.wrapping_neg() } else { *rhs };
        let (_, r) = a.div_rem(&b);
        if neg_a {
            r.wrapping_neg()
        } else {
            r
        }
    }

    pub fn addmod(&self, b: &Self, m: &Self) -> Self {
        if m.is_zero() {
            return Self::ZERO;
        }
        let (_, a_mod) = self.div_rem(m);
        let (_, b_mod) = b.div_rem(m);
        let (sum, overflow) = Self::add_with_carry(&a_mod, &b_mod);
        if overflow || sum.cmp_u(m) != core::cmp::Ordering::Less {
            // (a_mod + b_mod) < 2*m, so subtract m (with borrow if overflow)
            sum.wrapping_sub(m)
        } else {
            sum
        }
    }

    fn add_with_carry(a: &Self, b: &Self) -> (Self, bool) {
        let mut out = [0u64; 4];
        let mut carry = 0u128;
        for i in 0..4 {
            let s = a.0[i] as u128 + b.0[i] as u128 + carry;
            out[i] = s as u64;
            carry = s >> 64;
        }
        (Self(out), carry != 0)
    }

    pub fn mulmod(&self, b: &Self, m: &Self) -> Self {
        if m.is_zero() {
            return Self::ZERO;
        }
        let (_, a_mod) = self.div_rem(m);
        let (_, mut b_mod) = b.div_rem(m);
        let mut res = Self::ZERO;
        let bits = a_mod.bit_len();
        for i in 0..bits {
            if a_mod.bit(i) {
                res = res.addmod(&b_mod, m);
            }
            b_mod = b_mod.addmod(&b_mod, m);
        }
        res
    }

    pub fn exp(&self, exponent: &Self) -> Self {
        let mut base = *self;
        let mut res = Self::ONE;
        let bits = exponent.bit_len();
        for i in 0..bits {
            if exponent.bit(i) {
                res = res.wrapping_mul(&base);
            }
            base = base.wrapping_mul(&base);
        }
        res
    }

    // EVM SIGNEXTEND(byte_pos, x): sign-extends (byte_pos + 1)-byte integer to 256 bits
    // Uses explicit i8 -> i64 sign-extension so Wasm sign-extension instructions are actively exercised.
    pub fn signextend(&self, byte_pos: &Self) -> Self {
        if byte_pos.0[3] != 0 || byte_pos.0[2] != 0 || byte_pos.0[1] != 0 || byte_pos.0[0] >= 31 {
            return *self;
        }
        let bp = byte_pos.0[0] as usize;
        let limb_idx = bp / 8;
        let byte_in_limb = bp % 8;
        let shift = (byte_in_limb * 8) as u32;
        let target_byte = ((self.0[limb_idx] >> shift) & 0xFF) as i8;
        // Sign-extend i8 -> i64 -> u64
        let extended_i64: i64 = target_byte as i64;
        let fill_word: u64 = if extended_i64 < 0 { u64::MAX } else { 0 };

        let mut out = self.0;
        // Replace upper bits of limb_idx above byte_in_limb
        let keep_mask = if byte_in_limb == 7 {
            u64::MAX
        } else {
            (1u64 << ((byte_in_limb + 1) * 8)) - 1
        };
        out[limb_idx] = (out[limb_idx] & keep_mask) | (fill_word & !keep_mask);
        for i in (limb_idx + 1)..4 {
            out[i] = fill_word;
        }
        Self(out)
    }

    pub fn byte_at(&self, idx: &Self) -> Self {
        if idx.0[3] != 0 || idx.0[2] != 0 || idx.0[1] != 0 || idx.0[0] >= 32 {
            return Self::ZERO;
        }
        let pos = idx.0[0] as usize; // 0 = most significant byte
        let be = self.to_be_bytes();
        Self::from_u64(be[pos] as u64)
    }
}
