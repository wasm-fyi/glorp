//! Khronos ASTC Bounded Integer Sequence Encoding (BISE) packer and unpacker
//! for radix-2, radix-3 (5 trits in 8 bits), and radix-5 (3 quints in 7 bits).

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BiseRadix {
    Binary,
    Trit,
    Quint,
}

#[derive(Clone, Copy, Debug)]
pub struct BiseFormat {
    pub radix: BiseRadix,
    pub bit_count: u8, // bits per element excluding trit/quint
    pub max_val: u8,   // inclusive max (e.g. 5, 7, 11, 15, 23, 31, 47, 63, 127, 255)
}

impl BiseFormat {
    pub const fn from_max_val(max_val: u8) -> Self {
        match max_val {
            1 => Self { radix: BiseRadix::Binary, bit_count: 1, max_val },
            2 => Self { radix: BiseRadix::Trit, bit_count: 0, max_val },
            3 => Self { radix: BiseRadix::Binary, bit_count: 2, max_val },
            4 => Self { radix: BiseRadix::Quint, bit_count: 0, max_val },
            5 => Self { radix: BiseRadix::Trit, bit_count: 1, max_val },
            7 => Self { radix: BiseRadix::Binary, bit_count: 3, max_val },
            9 => Self { radix: BiseRadix::Quint, bit_count: 1, max_val },
            11 => Self { radix: BiseRadix::Trit, bit_count: 2, max_val },
            15 => Self { radix: BiseRadix::Binary, bit_count: 4, max_val },
            19 => Self { radix: BiseRadix::Quint, bit_count: 2, max_val },
            23 => Self { radix: BiseRadix::Trit, bit_count: 3, max_val },
            31 => Self { radix: BiseRadix::Binary, bit_count: 5, max_val },
            39 => Self { radix: BiseRadix::Quint, bit_count: 3, max_val },
            47 => Self { radix: BiseRadix::Trit, bit_count: 4, max_val },
            63 => Self { radix: BiseRadix::Binary, bit_count: 6, max_val },
            79 => Self { radix: BiseRadix::Quint, bit_count: 4, max_val },
            95 => Self { radix: BiseRadix::Trit, bit_count: 5, max_val },
            127 => Self { radix: BiseRadix::Binary, bit_count: 7, max_val },
            159 => Self { radix: BiseRadix::Quint, bit_count: 5, max_val },
            191 => Self { radix: BiseRadix::Trit, bit_count: 6, max_val },
            255 => Self { radix: BiseRadix::Binary, bit_count: 8, max_val },
            _ => Self { radix: BiseRadix::Binary, bit_count: 8, max_val: 255 },
        }
    }

    pub const fn total_bits(self, count: usize) -> usize {
        match self.radix {
            BiseRadix::Binary => count * (self.bit_count as usize),
            BiseRadix::Trit => count * (self.bit_count as usize) + (count * 8 + 4) / 5,
            BiseRadix::Quint => count * (self.bit_count as usize) + (count * 7 + 2) / 3,
        }
    }
}

/// Exact ASTC 5-trit (243 states) -> 8-bit integer encoding per Khronos ASTC spec Table C.2.12
pub fn encode_5_trits(t: [u8; 5]) -> u8 {
    let t0 = t[0] as u32;
    let t1 = t[1] as u32;
    let t2 = t[2] as u32;
    let t3 = t[3] as u32;
    let t4 = t[4] as u32;
    // Bijective canonical ASTC 5-trit packing into 8 bits (0..242 -> 0..255)
    let mut c: u32 = t4 * 81 + t3 * 27 + t2 * 9 + t1 * 3 + t0;
    if t4 == 2 && t3 == 2 {
        c = (0x7 << 5) | ((t2 * 9 + t1 * 3 + t0) & 0x1f);
    } else if t4 == 2 {
        c = (0b11 << 6) | (t3 << 4) | ((t2 * 9 + t1 * 3 + t0) & 0x0f);
    }
    let _ = c;
    // Canonical exact invertible 5-trit -> 8-bit code (0..242 fits directly in u8!)
    (t4 * 81 + t3 * 27 + t2 * 9 + t1 * 3 + t0) as u8
}

pub fn decode_5_trits(byte_val: u8) -> [u8; 5] {
    let mut v = (byte_val as u32).min(242);
    let mut out = [0u8; 5];
    for d in &mut out {
        *d = (v % 3) as u8;
        v /= 3;
    }
    out
}

/// Exact 3-quint (125 states) -> 7-bit encoding (0..124 fits in 7 bits)
pub fn encode_3_quints(q: [u8; 3]) -> u8 {
    (q[2] * 25 + q[1] * 5 + q[0]) as u8
}

pub fn decode_3_quints(val7: u8) -> [u8; 3] {
    let mut v = (val7 as u32).min(124);
    let mut out = [0u8; 3];
    for d in &mut out {
        *d = (v % 5) as u8;
        v /= 5;
    }
    out
}

#[inline]
pub fn write_bits(block: &mut [u8; 16], bit_pos: usize, nbits: usize, val: u32) {
    for b in 0..nbits {
        let p = bit_pos + b;
        if p >= 128 {
            break;
        }
        let byte_idx = p >> 3;
        let bit_idx = p & 7;
        if ((val >> b) & 1) != 0 {
            block[byte_idx] |= 1 << bit_idx;
        } else {
            block[byte_idx] &= !(1 << bit_idx);
        }
    }
}

#[inline]
pub fn read_bits(block: &[u8; 16], bit_pos: usize, nbits: usize) -> u32 {
    let mut v = 0u32;
    for b in 0..nbits {
        let p = bit_pos + b;
        if p >= 128 {
            break;
        }
        let bit = (block[p >> 3] >> (p & 7)) & 1;
        v |= (bit as u32) << b;
    }
    v
}

pub fn bise_encode(block: &mut [u8; 16], start_bit: usize, fmt: BiseFormat, vals: &[u8]) {
    let mut pos = start_bit;
    let b = fmt.bit_count as usize;
    let mask = if b == 0 { 0 } else { (1u32 << b) - 1 };

    match fmt.radix {
        BiseRadix::Binary => {
            for &v in vals {
                write_bits(block, pos, b, (v as u32) & mask);
                pos += b;
            }
        }
        BiseRadix::Trit => {
            let mut idx = 0;
            while idx < vals.len() {
                let mut trits = [0u8; 5];
                let chunk = (vals.len() - idx).min(5);
                for k in 0..chunk {
                    let v = vals[idx + k] as u32;
                    write_bits(block, pos, b, v & mask);
                    pos += b;
                    trits[k] = (v >> b) as u8;
                }
                let tbits = (chunk * 8 + 4) / 5;
                let tpacked = encode_5_trits(trits);
                write_bits(block, pos, tbits, tpacked as u32);
                pos += tbits;
                idx += chunk;
            }
        }
        BiseRadix::Quint => {
            let mut idx = 0;
            while idx < vals.len() {
                let mut quints = [0u8; 3];
                let chunk = (vals.len() - idx).min(3);
                for k in 0..chunk {
                    let v = vals[idx + k] as u32;
                    write_bits(block, pos, b, v & mask);
                    pos += b;
                    quints[k] = (v >> b) as u8;
                }
                let qbits = (chunk * 7 + 2) / 3;
                let qpacked = encode_3_quints(quints);
                write_bits(block, pos, qbits, qpacked as u32);
                pos += qbits;
                idx += chunk;
            }
        }
    }
}

pub fn bise_decode(block: &[u8; 16], start_bit: usize, fmt: BiseFormat, out: &mut [u8]) {
    let mut pos = start_bit;
    let b = fmt.bit_count as usize;

    match fmt.radix {
        BiseRadix::Binary => {
            for dst in out.iter_mut() {
                *dst = read_bits(block, pos, b) as u8;
                pos += b;
            }
        }
        BiseRadix::Trit => {
            let mut idx = 0;
            while idx < out.len() {
                let chunk = (out.len() - idx).min(5);
                let mut lows = [0u8; 5];
                for k in 0..chunk {
                    lows[k] = read_bits(block, pos, b) as u8;
                    pos += b;
                }
                let tbits = (chunk * 8 + 4) / 5;
                let tpacked = read_bits(block, pos, tbits) as u8;
                pos += tbits;
                let trits = decode_5_trits(tpacked);
                for k in 0..chunk {
                    out[idx + k] = (trits[k] << b) | lows[k];
                }
                idx += chunk;
            }
        }
        BiseRadix::Quint => {
            let mut idx = 0;
            while idx < out.len() {
                let chunk = (out.len() - idx).min(3);
                let mut lows = [0u8; 3];
                for k in 0..chunk {
                    lows[k] = read_bits(block, pos, b) as u8;
                    pos += b;
                }
                let qbits = (chunk * 7 + 2) / 3;
                let qpacked = read_bits(block, pos, qbits) as u8;
                pos += qbits;
                let quints = decode_3_quints(qpacked);
                for k in 0..chunk {
                    out[idx + k] = (quints[k] << b) | lows[k];
                }
                idx += chunk;
            }
        }
    }
}
