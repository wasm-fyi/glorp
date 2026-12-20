pub const HASH_BITS: usize = 15;
pub const HASH_SIZE: usize = 1 << HASH_BITS; // 32,768 entries
pub const HASH_MASK: usize = HASH_SIZE - 1;
pub const INVALID_POS: u32 = u32::MAX;

pub struct LzpTable {
    pub pred: [u32; HASH_SIZE],
}

impl LzpTable {
    pub const fn new() -> Self {
        Self {
            pred: [INVALID_POS; HASH_SIZE],
        }
    }

    pub fn reset(&mut self) {
        let mut i = 0;
        while i < HASH_SIZE {
            // SAFETY: i < HASH_SIZE
            unsafe {
                *self.pred.get_unchecked_mut(i) = INVALID_POS;
            }
            i += 1;
        }
    }

    #[inline(always)]
    fn get(&self, h: usize) -> u32 {
        // SAFETY: h & HASH_MASK < HASH_SIZE
        unsafe { *self.pred.get_unchecked(h & HASH_MASK) }
    }

    #[inline(always)]
    fn set(&mut self, h: usize, val: u32) {
        // SAFETY: h & HASH_MASK < HASH_SIZE
        unsafe {
            *self.pred.get_unchecked_mut(h & HASH_MASK) = val;
        }
    }
}

#[inline(always)]
fn context_hash(b0: u8, b1: u8, b2: u8) -> usize {
    let ctx = ((b0 as u32) << 16) | ((b1 as u32) << 8) | (b2 as u32);
    ((ctx.wrapping_mul(0x9E37_79B1)) >> (32 - HASH_BITS)) as usize & HASH_MASK
}

#[inline(always)]
unsafe fn rd(buf: &[u8], idx: usize) -> u8 {
    *buf.get_unchecked(idx)
}

#[inline(always)]
unsafe fn wr(buf: &mut [u8], idx: usize, val: u8) {
    *buf.get_unchecked_mut(idx) = val;
}

pub fn compress(table: &mut LzpTable, input: &[u8], output: &mut [u8]) -> Option<usize> {
    let n = input.len();
    if output.len() < 4 {
        return None;
    }

    unsafe {
        wr(output, 0, (n & 0xFF) as u8);
        wr(output, 1, ((n >> 8) & 0xFF) as u8);
        wr(output, 2, ((n >> 16) & 0xFF) as u8);
        wr(output, 3, ((n >> 24) & 0xFF) as u8);
    }
    let mut out_pos = 4usize;

    if n == 0 {
        return Some(out_pos);
    }

    table.reset();

    let seed_len = if n < 3 { n } else { 3 };
    if out_pos + seed_len > output.len() {
        return None;
    }
    let mut pos = 0usize;
    while pos < seed_len {
        unsafe {
            wr(output, out_pos, rd(input, pos));
        }
        out_pos += 1;
        pos += 1;
    }

    while pos < n {
        if out_pos >= output.len() {
            return None;
        }
        let flag_idx = out_pos;
        out_pos += 1;
        let mut flags: u8 = 0;
        let mut bit = 0u8;

        while bit < 8 && pos < n {
            // SAFETY: pos >= 3 and pos < n
            let h = unsafe {
                context_hash(rd(input, pos - 3), rd(input, pos - 2), rd(input, pos - 1))
            };
            let pred = table.get(h);
            table.set(h, pos as u32);

            if pred != INVALID_POS && (pred as usize) < pos {
                let p = pred as usize;
                // SAFETY: p < pos < n
                if unsafe { rd(input, p) == rd(input, pos) } {
                    let rem = n - pos;
                    let max_len = if rem < 256 { rem } else { 256 };
                    let mut mlen = 1usize;
                    while mlen < max_len
                        && unsafe { rd(input, p + mlen) == rd(input, pos + mlen) }
                    {
                        mlen += 1;
                    }

                    let mut k = 1usize;
                    while k < mlen {
                        let ip = pos + k;
                        let kh = unsafe {
                            context_hash(rd(input, ip - 3), rd(input, ip - 2), rd(input, ip - 1))
                        };
                        table.set(kh, ip as u32);
                        k += 1;
                    }

                    if out_pos >= output.len() {
                        return None;
                    }
                    unsafe {
                        wr(output, out_pos, (mlen - 1) as u8);
                    }
                    out_pos += 1;
                    flags |= 1u8 << bit;
                    pos += mlen;
                    bit += 1;
                    continue;
                }
            }

            if out_pos >= output.len() {
                return None;
            }
            unsafe {
                wr(output, out_pos, rd(input, pos));
            }
            out_pos += 1;
            pos += 1;
            bit += 1;
        }

        unsafe {
            wr(output, flag_idx, flags);
        }
    }

    Some(out_pos)
}

pub fn decompress(table: &mut LzpTable, input: &[u8], output: &mut [u8]) -> Option<usize> {
    if input.len() < 4 {
        return None;
    }

    let orig_len = unsafe {
        (rd(input, 0) as usize)
            | ((rd(input, 1) as usize) << 8)
            | ((rd(input, 2) as usize) << 16)
            | ((rd(input, 3) as usize) << 24)
    };
    if orig_len > output.len() {
        return None;
    }
    if orig_len == 0 {
        return Some(0);
    }

    table.reset();

    let mut in_pos = 4usize;
    let seed_len = if orig_len < 3 { orig_len } else { 3 };
    if in_pos + seed_len > input.len() {
        return None;
    }

    let mut out_pos = 0usize;
    while out_pos < seed_len {
        unsafe {
            wr(output, out_pos, rd(input, in_pos));
        }
        out_pos += 1;
        in_pos += 1;
    }

    while out_pos < orig_len {
        if in_pos >= input.len() {
            return None;
        }
        let flags = unsafe { rd(input, in_pos) };
        in_pos += 1;

        let mut bit = 0u8;
        while bit < 8 && out_pos < orig_len {
            if in_pos >= input.len() {
                return None;
            }

            let h = unsafe {
                context_hash(
                    rd(output, out_pos - 3),
                    rd(output, out_pos - 2),
                    rd(output, out_pos - 1),
                )
            };
            let pred = table.get(h);
            table.set(h, out_pos as u32);

            if (flags & (1u8 << bit)) != 0 {
                if pred == INVALID_POS || (pred as usize) >= out_pos {
                    return None;
                }
                let p = pred as usize;
                let mlen = unsafe { rd(input, in_pos) as usize } + 1;
                in_pos += 1;
                if out_pos + mlen > orig_len {
                    return None;
                }

                let mut k = 0usize;
                while k < mlen {
                    unsafe {
                        wr(output, out_pos + k, rd(output, p + k));
                    }
                    k += 1;
                }

                k = 1;
                while k < mlen {
                    let op = out_pos + k;
                    let kh = unsafe {
                        context_hash(rd(output, op - 3), rd(output, op - 2), rd(output, op - 1))
                    };
                    table.set(kh, op as u32);
                    k += 1;
                }

                out_pos += mlen;
            } else {
                unsafe {
                    wr(output, out_pos, rd(input, in_pos));
                }
                in_pos += 1;
                out_pos += 1;
            }
            bit += 1;
        }
    }

    Some(orig_len)
}
