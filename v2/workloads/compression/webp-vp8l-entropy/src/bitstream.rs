use alloc::vec;
use alloc::vec::Vec;

pub const MAX_HUFFMAN_BITS: usize = 15;

pub struct BitWriter {
    pub bytes: Vec<u8>,
    bit_buf: u64,
    bit_count: u32,
}

impl BitWriter {
    pub fn new() -> Self {
        Self {
            bytes: Vec::with_capacity(4096),
            bit_buf: 0,
            bit_count: 0,
        }
    }

    #[inline]
    pub fn write_bits(&mut self, val: u32, n_bits: u32) {
        if n_bits == 0 {
            return;
        }
        let mask = if n_bits >= 32 { u64::MAX } else { (1u64 << n_bits) - 1 };
        self.bit_buf |= ((val as u64) & mask) << self.bit_count;
        self.bit_count += n_bits;
        while self.bit_count >= 8 {
            self.bytes.push((self.bit_buf & 0xFF) as u8);
            self.bit_buf >>= 8;
            self.bit_count -= 8;
        }
    }

    pub fn align_and_finish(mut self) -> Vec<u8> {
        if self.bit_count > 0 {
            self.bytes.push((self.bit_buf & 0xFF) as u8);
        }
        self.bytes
    }
}

pub struct BitReader<'a> {
    data: &'a [u8],
    pos: usize,
    bit_buf: u64,
    bit_count: u32,
}

impl<'a> BitReader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self {
            data,
            pos: 0,
            bit_buf: 0,
            bit_count: 0,
        }
    }

    #[inline]
    fn fill(&mut self, needed: u32) -> bool {
        while self.bit_count < needed {
            if self.pos >= self.data.len() {
                return false;
            }
            self.bit_buf |= (self.data[self.pos] as u64) << self.bit_count;
            self.pos += 1;
            self.bit_count += 8;
        }
        true
    }

    #[inline]
    pub fn read_bits(&mut self, n_bits: u32) -> Option<u32> {
        if n_bits == 0 {
            return Some(0);
        }
        if !self.fill(n_bits) {
            return None;
        }
        let mask = if n_bits >= 32 { u64::MAX } else { (1u64 << n_bits) - 1 };
        let val = (self.bit_buf & mask) as u32;
        self.bit_buf >>= n_bits;
        self.bit_count -= n_bits;
        Some(val)
    }

    #[inline]
    pub fn peek_bits(&mut self, n_bits: u32) -> u32 {
        while self.bit_count < n_bits && self.pos < self.data.len() {
            self.bit_buf |= (self.data[self.pos] as u64) << self.bit_count;
            self.pos += 1;
            self.bit_count += 8;
        }
        let mask = (1u64 << n_bits) - 1;
        (self.bit_buf & mask) as u32
    }

    #[inline]
    pub fn drop_bits(&mut self, n_bits: u32) {
        self.bit_buf >>= n_bits;
        self.bit_count = self.bit_count.saturating_sub(n_bits);
    }
}

#[derive(Clone)]
pub struct HuffmanTree {
    pub code_lengths: Vec<u8>,
    pub codes: Vec<u32>,
    // Fast 10-bit LSB lookup table: (symbol << 5) | len, or 0 if > 10 bits / empty
    pub lut: Vec<u32>,
    // Fallback canonical decode arrays for codes > 10 bits
    pub counts: [u16; MAX_HUFFMAN_BITS + 1],
    pub symbols: Vec<u16>,
    pub single_symbol: Option<u16>,
}

const LUT_BITS: u32 = 10;
const LUT_SIZE: usize = 1 << LUT_BITS;

fn bit_reverse(mut code: u32, len: u8) -> u32 {
    let mut rev = 0u32;
    for _ in 0..len {
        rev = (rev << 1) | (code & 1);
        code >>= 1;
    }
    rev
}

pub fn build_code_lengths(freqs: &[u32], max_bits: usize) -> Vec<u8> {
    let n = freqs.len();
    let mut lengths = vec![0u8; n];
    let mut active: Vec<(u32, usize)> = Vec::new();
    for (sym, &f) in freqs.iter().enumerate() {
        if f > 0 {
            active.push((f, sym));
        }
    }
    if active.is_empty() {
        return lengths;
    }
    if active.len() == 1 {
        lengths[active[0].1] = 1;
        return lengths;
    }

    active.sort_unstable_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)));
    let m = active.len();
    let mut weight = Vec::with_capacity(m * 2);
    let mut parent = vec![-1i32; m * 2];
    for &(f, _) in &active {
        weight.push(f as u64);
    }

    let mut leaf = 0usize;
    let mut internal_head = m;
    for _ in 0..(m - 1) {
        let mut pick = || -> usize {
            if leaf < m && (internal_head >= weight.len() || weight[leaf] <= weight[internal_head]) {
                let idx = leaf;
                leaf += 1;
                idx
            } else {
                let idx = internal_head;
                internal_head += 1;
                idx
            }
        };
        let a = pick();
        let b = pick();
        let node = weight.len();
        weight.push(weight[a] + weight[b]);
        parent[a] = node as i32;
        parent[b] = node as i32;
    }

    let mut depth = vec![0usize; m];
    let mut overflow = false;
    for i in 0..m {
        let mut d = 0usize;
        let mut cur = i as i32;
        while parent[cur as usize] >= 0 {
            d += 1;
            cur = parent[cur as usize];
        }
        if d > max_bits {
            d = max_bits;
            overflow = true;
        }
        depth[i] = d;
    }

    if overflow {
        let target = 1usize << max_bits;
        let mut kraft: usize = depth.iter().map(|&d| 1usize << (max_bits - d)).sum();
        while kraft > target {
            let mut picked = None;
            for i in (0..m).rev() {
                if depth[i] < max_bits {
                    picked = Some(i);
                    break;
                }
            }
            if let Some(i) = picked {
                let d = depth[i];
                kraft -= 1usize << (max_bits - d);
                kraft += 1usize << (max_bits - d - 1);
                depth[i] = d + 1;
            } else {
                break;
            }
        }
        while kraft < target {
            for i in 0..m {
                if depth[i] > 1 {
                    let gain = 1usize << (max_bits - depth[i]);
                    if kraft + gain <= target {
                        kraft += gain;
                        depth[i] -= 1;
                        if kraft == target {
                            break;
                        }
                    }
                }
            }
        }
    }

    for (i, &(_, sym)) in active.iter().enumerate() {
        lengths[sym] = depth[i] as u8;
    }
    lengths
}

impl HuffmanTree {
    pub fn from_code_lengths(code_lengths: Vec<u8>) -> Self {
        let n = code_lengths.len();
        let mut counts = [0u16; MAX_HUFFMAN_BITS + 1];
        let mut active_count = 0usize;
        let mut last_sym = 0u16;
        for (sym, &l) in code_lengths.iter().enumerate() {
            if l > 0 && (l as usize) <= MAX_HUFFMAN_BITS {
                counts[l as usize] += 1;
                active_count += 1;
                last_sym = sym as u16;
            }
        }

        if active_count == 0 {
            return Self {
                code_lengths,
                codes: vec![0; n],
                lut: Vec::new(),
                counts,
                symbols: Vec::new(),
                single_symbol: Some(0),
            };
        }
        if active_count == 1 {
            return Self {
                code_lengths,
                codes: vec![0; n],
                lut: Vec::new(),
                counts,
                symbols: vec![last_sym],
                single_symbol: Some(last_sym),
            };
        }

        let mut next_code = [0u32; MAX_HUFFMAN_BITS + 1];
        let mut code = 0u32;
        for bits in 1..=MAX_HUFFMAN_BITS {
            code = (code + counts[bits - 1] as u32) << 1;
            next_code[bits] = code;
        }

        let mut codes = vec![0u32; n];
        let mut lut = vec![0u32; LUT_SIZE];
        let mut offsets = [0usize; MAX_HUFFMAN_BITS + 1];
        let mut total_syms = 0usize;
        for bits in 1..=MAX_HUFFMAN_BITS {
            offsets[bits] = total_syms;
            total_syms += counts[bits] as usize;
        }
        let mut symbols = vec![0u16; total_syms];

        for sym in 0..n {
            let l = code_lengths[sym];
            if l > 0 {
                let c = next_code[l as usize];
                next_code[l as usize] += 1;
                let rev = bit_reverse(c, l);
                codes[sym] = rev;
                symbols[offsets[l as usize]] = sym as u16;
                offsets[l as usize] += 1;

                if (l as u32) <= LUT_BITS {
                    let step = 1usize << l;
                    let entry = ((sym as u32) << 5) | (l as u32);
                    let mut idx = rev as usize;
                    while idx < LUT_SIZE {
                        lut[idx] = entry;
                        idx += step;
                    }
                }
            }
        }

        Self {
            code_lengths,
            codes,
            lut,
            counts,
            symbols,
            single_symbol: None,
        }
    }

    #[inline]
    pub fn write_symbol(&self, bw: &mut BitWriter, sym: usize) {
        if self.single_symbol.is_some() {
            return;
        }
        let len = self.code_lengths[sym] as u32;
        bw.write_bits(self.codes[sym], len);
    }

    #[inline]
    pub fn read_symbol(&self, br: &mut BitReader<'_>) -> Option<u16> {
        if let Some(s) = self.single_symbol {
            return Some(s);
        }
        let peek = br.peek_bits(LUT_BITS) as usize;
        let entry = self.lut[peek];
        if entry != 0 {
            let len = entry & 0x1F;
            br.drop_bits(len);
            return Some((entry >> 5) as u16);
        }
        // Fallback bit-by-bit canonical decode for codes > 10 bits
        let mut code = 0i32;
        let mut first = 0i32;
        let mut index = 0usize;
        for len in 1..=MAX_HUFFMAN_BITS {
            let b = br.read_bits(1)? as i32;
            code |= b;
            let cnt = self.counts[len] as i32;
            if code - cnt < first {
                return Some(self.symbols[index + (code - first) as usize]);
            }
            index += cnt as usize;
            first = (first + cnt) << 1;
            code <<= 1;
        }
        None
    }
}

pub fn write_huffman_tree(bw: &mut BitWriter, tree: &HuffmanTree) {
    if let Some(sym) = tree.single_symbol {
        bw.write_bits(1, 1); // simple code length code
        if sym <= 1 {
            bw.write_bits(0, 1); // 1 symbol
            bw.write_bits(0, 1); // 1-bit symbol
            bw.write_bits(sym as u32, 1);
        } else {
            bw.write_bits(0, 1); // 1 symbol
            bw.write_bits(1, 1); // 8-bit symbol
            bw.write_bits(sym as u32, 8);
        }
        return;
    }

    bw.write_bits(0, 1); // normal code length code
    const CL_ORDER: [usize; 19] = [
        17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
    ];
    let n = tree.code_lengths.len();
    let mut trimmed = n;
    while trimmed > 1 && tree.code_lengths[trimmed - 1] == 0 {
        trimmed -= 1;
    }

    // Encode code lengths directly (0..15) + RLE zero runs (17: 3..10, 18: 11..138)
    let mut cl_syms: Vec<(usize, u32)> = Vec::with_capacity(trimmed);
    let mut cl_freqs = [0u32; 19];
    let mut i = 0;
    while i < trimmed {
        let len = tree.code_lengths[i] as usize;
        if len == 0 {
            let mut run = 1;
            while i + run < trimmed && tree.code_lengths[i + run] == 0 {
                run += 1;
            }
            while run >= 3 {
                if run >= 11 {
                    let take = run.min(138);
                    cl_syms.push((18, (take - 11) as u32));
                    cl_freqs[18] += 1;
                    run -= take;
                    i += take;
                } else {
                    let take = run.min(10);
                    cl_syms.push((17, (take - 3) as u32));
                    cl_freqs[17] += 1;
                    run -= take;
                    i += take;
                }
            }
            while run > 0 {
                cl_syms.push((0, 0));
                cl_freqs[0] += 1;
                run -= 1;
                i += 1;
            }
        } else {
            cl_syms.push((len, 0));
            cl_freqs[len] += 1;
            i += 1;
        }
    }

    let cl_lens = build_code_lengths(&cl_freqs, 7);
    let cl_tree = HuffmanTree::from_code_lengths(cl_lens);

    let mut num_cl = 19usize;
    while num_cl > 4 && cl_tree.code_lengths[CL_ORDER[num_cl - 1]] == 0 {
        num_cl -= 1;
    }
    bw.write_bits((num_cl - 4) as u32, 4);
    for &idx in CL_ORDER.iter().take(num_cl) {
        bw.write_bits(cl_tree.code_lengths[idx] as u32, 3);
    }

    bw.write_bits(1, 1); // use max_symbol = trimmed
    let sym_bits = (32 - (trimmed as u32).leading_zeros()).max(2);
    let length_nbits = ((sym_bits + 1) & !1).max(2).min(16);
    bw.write_bits((length_nbits - 2) / 2, 3);
    bw.write_bits((trimmed - 2) as u32, length_nbits);

    for &(sym, extra) in &cl_syms {
        cl_tree.write_symbol(bw, sym);
        if sym == 17 {
            bw.write_bits(extra, 3);
        } else if sym == 18 {
            bw.write_bits(extra, 7);
        }
    }
}

pub fn read_huffman_tree(br: &mut BitReader<'_>, alphabet_size: usize) -> Option<HuffmanTree> {
    let is_simple = br.read_bits(1)?;
    if is_simple == 1 {
        let num_syms = br.read_bits(1)? + 1;
        let is_8bit = br.read_bits(1)?;
        let sym0 = br.read_bits(if is_8bit == 1 { 8 } else { 1 })? as usize;
        let mut lens = vec![0u8; alphabet_size];
        if sym0 < alphabet_size {
            lens[sym0] = 1;
        }
        if num_syms == 2 {
            let sym1 = br.read_bits(8)? as usize;
            if sym1 < alphabet_size {
                lens[sym1] = 1;
            }
        }
        return Some(HuffmanTree::from_code_lengths(lens));
    }

    const CL_ORDER: [usize; 19] = [
        17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
    ];
    let num_cl = (br.read_bits(4)? + 4) as usize;
    let mut cl_lens = vec![0u8; 19];
    for i in 0..num_cl {
        cl_lens[CL_ORDER[i]] = br.read_bits(3)? as u8;
    }
    let cl_tree = HuffmanTree::from_code_lengths(cl_lens);

    let use_max_sym = br.read_bits(1)?;
    let max_sym = if use_max_sym == 1 {
        let len_nbits = 2 + 2 * br.read_bits(3)?;
        (br.read_bits(len_nbits)? as usize + 2).min(alphabet_size)
    } else {
        alphabet_size
    };

    let mut code_lengths = vec![0u8; alphabet_size];
    let mut i = 0usize;
    let mut prev_len = 8u8;
    while i < max_sym {
        let sym = cl_tree.read_symbol(br)? as usize;
        if sym < 16 {
            code_lengths[i] = sym as u8;
            if sym > 0 {
                prev_len = sym as u8;
            }
            i += 1;
        } else if sym == 16 {
            let rep = br.read_bits(2)? as usize + 3;
            for _ in 0..rep {
                if i < max_sym {
                    code_lengths[i] = prev_len;
                    i += 1;
                }
            }
        } else if sym == 17 {
            let rep = br.read_bits(3)? as usize + 3;
            for _ in 0..rep {
                if i < max_sym {
                    code_lengths[i] = 0;
                    i += 1;
                }
            }
        } else if sym == 18 {
            let rep = br.read_bits(7)? as usize + 11;
            for _ in 0..rep {
                if i < max_sym {
                    code_lengths[i] = 0;
                    i += 1;
                }
            }
        } else {
            return None;
        }
    }

    Some(HuffmanTree::from_code_lengths(code_lengths))
}
