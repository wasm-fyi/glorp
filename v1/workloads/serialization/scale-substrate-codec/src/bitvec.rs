use crate::compact::{decode_compact_u32, encode_compact_u32, Reader, Writer};

pub const MAX_BITVEC_BYTES: usize = 64;

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct BitVecLsb0 {
    pub bit_len: u16,
    pub bytes: [u8; MAX_BITVEC_BYTES],
}

impl BitVecLsb0 {
    pub const fn new() -> Self {
        Self {
            bit_len: 0,
            bytes: [0u8; MAX_BITVEC_BYTES],
        }
    }

    pub fn push_bit(&mut self, bit: bool) -> bool {
        let idx = self.bit_len as usize;
        let byte_idx = idx >> 3;
        if byte_idx >= MAX_BITVEC_BYTES {
            return false;
        }
        if bit {
            self.bytes[byte_idx] |= 1u8 << (idx & 7);
        }
        self.bit_len += 1;
        true
    }

    pub fn byte_len(&self) -> usize {
        ((self.bit_len as usize) + 7) >> 3
    }

    pub fn encode(&self, w: &mut Writer) {
        encode_compact_u32(w, self.bit_len as u32);
        let bl = self.byte_len();
        w.write_bytes(&self.bytes[..bl]);
    }

    pub fn decode(r: &mut Reader) -> Option<Self> {
        let bit_len = decode_compact_u32(r)?;
        if bit_len > (MAX_BITVEC_BYTES as u32) * 8 {
            return None;
        }
        let byte_len = ((bit_len as usize) + 7) >> 3;
        let src = r.read_bytes(byte_len)?;
        let mut bv = Self::new();
        bv.bit_len = bit_len as u16;
        let mut i = 0;
        while i < byte_len {
            bv.bytes[i] = src[i];
            i += 1;
        }
        /* Reject non-canonical trailing unused bits in final byte */
        let rem = (bit_len as usize) & 7;
        if rem != 0 && byte_len > 0 {
            let mask = (1u8 << rem) - 1;
            if (bv.bytes[byte_len - 1] & !mask) != 0 {
                return None;
            }
        }
        Some(bv)
    }
}
