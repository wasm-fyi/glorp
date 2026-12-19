use alloc::vec::Vec;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum BitseryError {
    DataOverflow,
    MaxSizeExceeded,
    InvalidRange,
    InvalidData,
}

#[inline]
pub const fn bits_required(max_value: u32) -> u8 {
    if max_value == 0 {
        0
    } else {
        (32 - max_value.leading_zeros()) as u8
    }
}

#[inline(never)]
pub fn sign_extend_i8(v: u8) -> i32 {
    (v as i8) as i32
}

#[inline(never)]
pub fn sign_extend_i16(v: u16) -> i32 {
    (v as i16) as i32
}

#[inline(never)]
pub fn quantize_saturating_f32(val: f32, min: f32, max: f32, bits: u8) -> u32 {
    let max_q = ((1u64 << bits) - 1) as f32;
    let span = max - min;
    let scaled = ((val - min) / span) * max_q + 0.5;
    // Emits Wasm2 i32.trunc_sat_f32_s when nontrapping-fptoint is enabled
    let q_signed = scaled as i32;
    if q_signed <= 0 {
        0
    } else {
        let max_i = ((1u64 << bits) - 1) as i32;
        if q_signed >= max_i {
            max_i as u32
        } else {
            q_signed as u32
        }
    }
}

#[inline]
pub fn dequantize_f32(q: u32, min: f32, max: f32, bits: u8) -> f32 {
    let max_q = ((1u64 << bits) - 1) as f32;
    min + ((q as f32) / max_q) * (max - min)
}

pub struct BitWriter {
    bytes: Vec<u8>,
    scratch: u64,
    scratch_bits: u8,
}

impl BitWriter {
    pub fn with_capacity(byte_cap: usize) -> Self {
        Self {
            bytes: Vec::with_capacity(byte_cap),
            scratch: 0,
            scratch_bits: 0,
        }
    }

    pub fn write_bits(&mut self, value: u64, bits: u8) {
        if bits == 0 {
            return;
        }
        let mask = if bits == 64 { u64::MAX } else { (1u64 << bits) - 1 };
        let v = value & mask;
        if self.scratch_bits + bits <= 64 {
            self.scratch |= v << self.scratch_bits;
            self.scratch_bits += bits;
        } else {
            let low_bits = 64 - self.scratch_bits;
            self.scratch |= (v & ((1u64 << low_bits) - 1)) << self.scratch_bits;
            self.bytes.extend_from_slice(&self.scratch.to_le_bytes());
            self.scratch = v >> low_bits;
            self.scratch_bits = bits - low_bits;
        }
        while self.scratch_bits >= 8 {
            self.bytes.push((self.scratch & 0xFF) as u8);
            self.scratch >>= 8;
            self.scratch_bits -= 8;
        }
    }

    pub fn write_bool(&mut self, b: bool) {
        self.write_bits(if b { 1 } else { 0 }, 1);
    }

    pub fn write_signed_bits(&mut self, v: i32, bits: u8) {
        let mask = if bits >= 32 { u64::MAX } else { (1u64 << bits) - 1 };
        self.write_bits((v as u32 as u64) & mask, bits);
    }

    pub fn write_value_range(&mut self, val: i32, min: i32, max: i32) -> Result<(), BitseryError> {
        if val < min || val > max {
            return Err(BitseryError::InvalidRange);
        }
        let span = (max as i64 - min as i64) as u32;
        let bits = bits_required(span);
        let offset = (val as i64 - min as i64) as u64;
        self.write_bits(offset, bits);
        Ok(())
    }

    pub fn write_float_quantized(&mut self, val: f32, min: f32, max: f32, bits: u8) {
        let q = quantize_saturating_f32(val, min, max, bits);
        self.write_bits(q as u64, bits);
    }

    pub fn write_bounded_len(&mut self, len: usize, max_items: usize) -> Result<(), BitseryError> {
        if len > max_items {
            return Err(BitseryError::MaxSizeExceeded);
        }
        let bits = bits_required(max_items as u32);
        self.write_bits(len as u64, bits);
        Ok(())
    }

    #[allow(dead_code)]
    pub fn align(&mut self) {
        if self.scratch_bits > 0 {
            self.bytes.push((self.scratch & 0xFF) as u8);
            self.scratch = 0;
            self.scratch_bits = 0;
        }
    }

    pub fn finish(mut self) -> (Vec<u8>, usize) {
        let total_bits = self.bytes.len() * 8 + self.scratch_bits as usize;
        self.align();
        (self.bytes, total_bits)
    }
}

pub struct BitReader<'a> {
    bytes: &'a [u8],
    byte_pos: usize,
    scratch: u64,
    scratch_bits: u8,
}

impl<'a> BitReader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self {
            bytes,
            byte_pos: 0,
            scratch: 0,
            scratch_bits: 0,
        }
    }

    #[inline]
    fn refill(&mut self, needed: u8) -> Result<(), BitseryError> {
        while self.scratch_bits < needed {
            if self.byte_pos >= self.bytes.len() {
                return Err(BitseryError::DataOverflow);
            }
            self.scratch |= (self.bytes[self.byte_pos] as u64) << self.scratch_bits;
            self.byte_pos += 1;
            self.scratch_bits += 8;
        }
        Ok(())
    }

    pub fn read_bits(&mut self, bits: u8) -> Result<u64, BitseryError> {
        if bits == 0 {
            return Ok(0);
        }
        if bits <= 56 {
            self.refill(bits)?;
            let mask = (1u64 << bits) - 1;
            let v = self.scratch & mask;
            self.scratch >>= bits;
            self.scratch_bits -= bits;
            Ok(v)
        } else {
            let low = self.read_bits(32)?;
            let high = self.read_bits(bits - 32)?;
            Ok(low | (high << 32))
        }
    }

    pub fn read_bool(&mut self) -> Result<bool, BitseryError> {
        Ok(self.read_bits(1)? != 0)
    }

    pub fn read_signed_bits(&mut self, bits: u8) -> Result<i32, BitseryError> {
        let raw = self.read_bits(bits)? as u32;
        if bits == 8 {
            Ok(sign_extend_i8(raw as u8))
        } else if bits == 16 {
            Ok(sign_extend_i16(raw as u16))
        } else if bits >= 32 {
            Ok(raw as i32)
        } else {
            let shift = 32 - bits;
            Ok(((raw << shift) as i32) >> shift)
        }
    }

    pub fn read_value_range(&mut self, min: i32, max: i32) -> Result<i32, BitseryError> {
        let span = (max as i64 - min as i64) as u32;
        let bits = bits_required(span);
        let offset = self.read_bits(bits)? as u32;
        if offset > span {
            return Err(BitseryError::InvalidRange);
        }
        Ok((min as i64 + offset as i64) as i32)
    }

    pub fn read_float_quantized(&mut self, min: f32, max: f32, bits: u8) -> Result<f32, BitseryError> {
        let q = self.read_bits(bits)? as u32;
        Ok(dequantize_f32(q, min, max, bits))
    }

    pub fn read_bounded_len(&mut self, max_items: usize) -> Result<usize, BitseryError> {
        let bits = bits_required(max_items as u32);
        let len = self.read_bits(bits)? as usize;
        if len > max_items {
            return Err(BitseryError::MaxSizeExceeded);
        }
        Ok(len)
    }

    #[allow(dead_code)]
    pub fn align(&mut self) {
        let rem = self.scratch_bits & 7;
        if rem > 0 {
            self.scratch >>= rem;
            self.scratch_bits -= rem;
        }
    }
}
