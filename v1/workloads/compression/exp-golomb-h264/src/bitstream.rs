/// MSB-first bitstream writer and MSB bit-scanner cursor for H.264/HEVC RBSP streams.
pub struct BitWriter<'a> {
    buf: &'a mut [u8],
    byte_pos: usize,
    bit_acc: u64,
    bits_in_acc: u32,
    total_bits: usize,
}

impl<'a> BitWriter<'a> {
    pub fn new(buf: &'a mut [u8]) -> Self {
        Self {
            buf,
            byte_pos: 0,
            bit_acc: 0,
            bits_in_acc: 0,
            total_bits: 0,
        }
    }

    /// Write `nbits` (0..=32) from the LSBs of `val` in MSB-first order.
    pub fn write_bits(&mut self, val: u32, nbits: u32) -> bool {
        if nbits == 0 {
            return true;
        }
        if nbits > 32 {
            return false;
        }
        let mask = if nbits == 32 {
            u64::MAX >> 32
        } else {
            (1u64 << nbits) - 1
        };
        let masked = (val as u64) & mask;
        self.bit_acc = (self.bit_acc << nbits) | masked;
        self.bits_in_acc += nbits;
        self.total_bits += nbits as usize;

        while self.bits_in_acc >= 8 {
            self.bits_in_acc -= 8;
            let byte = ((self.bit_acc >> self.bits_in_acc) & 0xff) as u8;
            if let Some(slot) = self.buf.get_mut(self.byte_pos) {
                *slot = byte;
                self.byte_pos += 1;
            } else {
                return false;
            }
        }
        true
    }

    #[inline]
    pub fn write_bit(&mut self, bit: u32) -> bool {
        self.write_bits(bit & 1, 1)
    }

    /// Emit H.264 RBSP trailing bits (`rbsp_stop_one_bit` = 1, then zero-pad to byte boundary).
    pub fn write_rbsp_trailing_bits(&mut self) -> bool {
        if !self.write_bit(1) {
            return false;
        }
        self.flush_zero_pad()
    }

    pub fn flush_zero_pad(&mut self) -> bool {
        if self.bits_in_acc > 0 {
            let pad = 8 - self.bits_in_acc;
            let byte = ((self.bit_acc << pad) & 0xff) as u8;
            if let Some(slot) = self.buf.get_mut(self.byte_pos) {
                *slot = byte;
                self.byte_pos += 1;
                self.bits_in_acc = 0;
                self.bit_acc = 0;
            } else {
                return false;
            }
        }
        true
    }

    pub fn bytes_written(&self) -> usize {
        self.byte_pos
    }

    pub fn bits_written(&self) -> usize {
        self.total_bits
    }
}

/// MSB-first bitstream reader with fast MSB leading-zero scanner.
pub struct BitReader<'a> {
    buf: &'a [u8],
    bit_pos: usize,
    total_bits: usize,
}

impl<'a> BitReader<'a> {
    pub fn new(buf: &'a [u8]) -> Self {
        Self {
            buf,
            bit_pos: 0,
            total_bits: buf.len() * 8,
        }
    }

    #[inline]
    pub fn bits_remaining(&self) -> usize {
        self.total_bits.saturating_sub(self.bit_pos)
    }

    #[inline]
    pub fn bit_position(&self) -> usize {
        self.bit_pos
    }

    /// Read a single bit (0 or 1).
    pub fn read_bit(&mut self) -> Option<u32> {
        if self.bit_pos >= self.total_bits {
            return None;
        }
        let byte_idx = self.bit_pos >> 3;
        let bit_offset = 7 - (self.bit_pos & 7);
        let b = *self.buf.get(byte_idx)?;
        self.bit_pos += 1;
        Some(((b >> bit_offset) & 1) as u32)
    }

    /// Read `nbits` (0..=32) in MSB-first order.
    pub fn read_bits(&mut self, nbits: u32) -> Option<u32> {
        if nbits == 0 {
            return Some(0);
        }
        if nbits > 32 || self.bits_remaining() < nbits as usize {
            return None;
        }
        let mut acc: u32 = 0;
        let mut rem = nbits;
        while rem > 0 {
            let byte_idx = self.bit_pos >> 3;
            let bit_in_byte = (self.bit_pos & 7) as u32;
            let avail = 8 - bit_in_byte;
            let take = if rem < avail { rem } else { avail };
            let b = *self.buf.get(byte_idx)? as u32;
            let shift = avail - take;
            let mask = (1u32 << take) - 1;
            acc = (acc << take) | ((b >> shift) & mask);
            self.bit_pos += take as usize;
            rem -= take;
        }
        Some(acc)
    }

    /// MSB bit-scanner: counts consecutive zero bits up to the terminating `1` bit,
    /// consuming both the leading zeros and the `1` delimiter bit.
    pub fn scan_leading_zeros_and_stop_bit(&mut self) -> Option<u32> {
        let mut zeros: u32 = 0;
        while self.bit_pos < self.total_bits {
            let byte_idx = self.bit_pos >> 3;
            let bit_in_byte = (self.bit_pos & 7) as u32;
            let b = *self.buf.get(byte_idx)?;
            // Shift the unread bits of this byte to the MSB position of a u32.
            let shifted = (b as u32) << (24 + bit_in_byte);
            let avail = 8 - bit_in_byte;
            if shifted == 0 {
                zeros += avail;
                self.bit_pos += avail as usize;
                if zeros > 31 {
                    return None;
                }
            } else {
                let lz = shifted.leading_zeros();
                if lz < avail {
                    zeros += lz;
                    if zeros > 31 {
                        return None;
                    }
                    // Consume the `lz` zero bits AND the following `1` bit.
                    self.bit_pos += (lz + 1) as usize;
                    return Some(zeros);
                } else {
                    zeros += avail;
                    self.bit_pos += avail as usize;
                    if zeros > 31 {
                        return None;
                    }
                }
            }
        }
        None
    }

    /// Skip trailing RBSP alignment bits after verifying stop bit.
    pub fn read_rbsp_trailing_bits(&mut self) -> bool {
        if self.read_bit() != Some(1) {
            return false;
        }
        while (self.bit_pos & 7) != 0 {
            if self.read_bit() != Some(0) {
                return false;
            }
        }
        true
    }
}
