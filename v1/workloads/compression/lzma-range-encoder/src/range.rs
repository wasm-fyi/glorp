use crate::state::{MOVE_BITS, PROB_BITS};

const TOP_VALUE: u32 = 1 << 24;
const BIT_MODEL_TOTAL: u32 = 1 << PROB_BITS; // 2048

/// Precomputed bit-price table: price for probability bucket p >> 4 (6-bit fractional bits)
/// Matches LZMA's standard 128-entry probability-to-cost table (`-log2(p / 2048) * 64`).
pub const BIT_PRICE_SHIFT_BITS: u32 = 6;
pub const BIT_PRICE_TABLE: [u32; 128] = [
    512, 405, 344, 304, 274, 250, 231, 214,
    200, 188, 177, 167, 158, 150, 142, 135,
    129, 123, 117, 112, 107, 102,  98,  93,
     89,  85,  82,  78,  75,  72,  69,  66,
     63,  60,  58,  55,  53,  50,  48,  46,
     44,  42,  40,  38,  36,  35,  33,  31,
     30,  28,  27,  26,  24,  23,  22,  21,
     19,  18,  17,  16,  15,  14,  13,  12,
     12,  11,  10,   9,   9,   8,   7,   7,
      6,   6,   5,   5,   4,   4,   3,   3,
      3,   2,   2,   2,   2,   1,   1,   1,
      1,   1,   1,   1,   0,   0,   0,   0,
      0,   0,   0,   0,   0,   0,   0,   0,
      0,   0,   0,   0,   0,   0,   0,   0,
      0,   0,   0,   0,   0,   0,   0,   0,
      0,   0,   0,   0,   0,   0,   0,   0,
];

#[inline]
pub fn get_bit_price(prob: u16, bit: u32) -> u32 {
    let idx = if bit == 0 {
        (prob as usize) >> 4
    } else {
        ((BIT_MODEL_TOTAL - (prob as u32)) as usize) >> 4
    };
    BIT_PRICE_TABLE[idx & 127]
}

#[inline]
pub fn get_bit_price0(prob: u16) -> u32 {
    BIT_PRICE_TABLE[((prob as usize) >> 4) & 127]
}

#[inline]
pub fn get_bit_price1(prob: u16) -> u32 {
    BIT_PRICE_TABLE[(((BIT_MODEL_TOTAL - (prob as u32)) as usize) >> 4) & 127]
}

/// 32-bit normalized LZMA range encoder with carry propagation cache
pub struct RangeEncoder<'a> {
    out: &'a mut [u8],
    pos: usize,
    low: u64,
    range: u32,
    cache_size: u32,
    cache: u8,
    overflow: bool,
}

impl<'a> RangeEncoder<'a> {
    pub fn new(out: &'a mut [u8], start_pos: usize) -> Self {
        Self {
            out,
            pos: start_pos,
            low: 0,
            range: 0xFFFF_FFFF,
            cache_size: 1,
            cache: 0,
            overflow: false,
        }
    }

    #[inline]
    pub fn written(&self) -> usize {
        self.pos
    }

    #[inline]
    pub fn has_overflow(&self) -> bool {
        self.overflow
    }

    #[inline]
    fn write_byte(&mut self, b: u8) {
        if self.pos < self.out.len() {
            self.out[self.pos] = b;
            self.pos += 1;
        } else {
            self.overflow = true;
        }
    }

    #[inline]
    fn shift_low(&mut self) {
        let low_hi = (self.low >> 32) as u32;
        if (self.low as u32) < 0xFF00_0000 || low_hi != 0 {
            let mut temp = self.cache;
            loop {
                self.write_byte(temp.wrapping_add(low_hi as u8));
                temp = 0xFF;
                self.cache_size -= 1;
                if self.cache_size == 0 {
                    break;
                }
            }
            self.cache = ((self.low as u32) >> 24) as u8;
        }
        self.cache_size += 1;
        self.low = ((self.low as u32) << 8) as u64;
    }

    #[inline]
    pub fn encode_bit(&mut self, prob: &mut u16, bit: u32) {
        let p = *prob as u32;
        let bound = (self.range >> PROB_BITS) * p;
        if bit == 0 {
            self.range = bound;
            *prob = (p + ((BIT_MODEL_TOTAL - p) >> MOVE_BITS)) as u16;
        } else {
            self.low += bound as u64;
            self.range -= bound;
            *prob = (p - (p >> MOVE_BITS)) as u16;
        }
        if self.range < TOP_VALUE {
            self.range <<= 8;
            self.shift_low();
        }
    }

    pub fn encode_direct_bits(&mut self, val: u32, mut num_bits: u32) {
        while num_bits > 0 {
            num_bits -= 1;
            self.range >>= 1;
            if ((val >> num_bits) & 1) != 0 {
                self.low += self.range as u64;
            }
            if self.range < TOP_VALUE {
                self.range <<= 8;
                self.shift_low();
            }
        }
    }

    pub fn encode_bit_tree(&mut self, probs: &mut [u16], num_bits: u32, symbol: u32) {
        let mut m = 1usize;
        let mut bit_idx = num_bits;
        while bit_idx > 0 {
            bit_idx -= 1;
            let bit = (symbol >> bit_idx) & 1;
            self.encode_bit(&mut probs[m], bit);
            m = (m << 1) | (bit as usize);
        }
    }

    pub fn encode_bit_tree_reverse(
        &mut self,
        probs: &mut [u16],
        offset: usize,
        num_bits: u32,
        mut symbol: u32,
    ) {
        let mut m = 1usize;
        let mut i = 0u32;
        while i < num_bits {
            let bit = symbol & 1;
            self.encode_bit(&mut probs[offset + m], bit);
            m = (m << 1) | (bit as usize);
            symbol >>= 1;
            i += 1;
        }
    }

    pub fn flush(&mut self) {
        for _ in 0..5 {
            self.shift_low();
        }
    }
}

/// 32-bit normalized LZMA range decoder
pub struct RangeDecoder<'a> {
    input: &'a [u8],
    pos: usize,
    range: u32,
    code: u32,
    corrupted: bool,
}

impl<'a> RangeDecoder<'a> {
    pub fn new(input: &'a [u8], start_pos: usize) -> Option<Self> {
        if start_pos + 5 > input.len() {
            return None;
        }
        // First byte of standard LZMA range stream must be 0x00
        if input[start_pos] != 0 {
            return None;
        }
        let mut code = 0u32;
        for i in 1..5 {
            code = (code << 8) | (input[start_pos + i] as u32);
        }
        Some(Self {
            input,
            pos: start_pos + 5,
            range: 0xFFFF_FFFF,
            code,
            corrupted: false,
        })
    }

    #[inline]
    pub fn is_finished_ok(&self) -> bool {
        !self.corrupted && self.code == 0
    }

    #[inline]
    fn read_byte(&mut self) -> u8 {
        if self.pos < self.input.len() {
            let b = self.input[self.pos];
            self.pos += 1;
            b
        } else {
            self.corrupted = true;
            0
        }
    }

    #[inline]
    pub fn decode_bit(&mut self, prob: &mut u16) -> u32 {
        let p = *prob as u32;
        let bound = (self.range >> PROB_BITS) * p;
        let bit = if self.code < bound {
            self.range = bound;
            *prob = (p + ((BIT_MODEL_TOTAL - p) >> MOVE_BITS)) as u16;
            0
        } else {
            self.range -= bound;
            self.code -= bound;
            *prob = (p - (p >> MOVE_BITS)) as u16;
            1
        };
        if self.range < TOP_VALUE {
            self.code = (self.code << 8) | (self.read_byte() as u32);
            self.range <<= 8;
        }
        bit
    }

    pub fn decode_direct_bits(&mut self, mut num_bits: u32) -> u32 {
        let mut res = 0u32;
        while num_bits > 0 {
            self.range >>= 1;
            self.code = self.code.wrapping_sub(self.range);
            let t = 0u32.wrapping_sub(self.code >> 31);
            self.code = self.code.wrapping_add(self.range & t);
            res = (res << 1) | t.wrapping_add(1);
            if self.range < TOP_VALUE {
                self.code = (self.code << 8) | (self.read_byte() as u32);
                self.range <<= 8;
            }
            num_bits -= 1;
        }
        res
    }

    pub fn decode_bit_tree(&mut self, probs: &mut [u16], num_bits: u32) -> u32 {
        let mut m = 1usize;
        let mut i = 0u32;
        while i < num_bits {
            let bit = self.decode_bit(&mut probs[m]);
            m = (m << 1) | (bit as usize);
            i += 1;
        }
        (m as u32) - (1u32 << num_bits)
    }

    pub fn decode_bit_tree_reverse(
        &mut self,
        probs: &mut [u16],
        offset: usize,
        num_bits: u32,
    ) -> u32 {
        let mut m = 1usize;
        let mut symbol = 0u32;
        let mut i = 0u32;
        while i < num_bits {
            let bit = self.decode_bit(&mut probs[offset + m]);
            m = (m << 1) | (bit as usize);
            symbol |= bit << i;
            i += 1;
        }
        symbol
    }
}
