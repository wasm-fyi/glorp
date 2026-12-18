/// RFC 8439 Poly1305 authenticator using radix 2^26 limbs (5 x 26 = 130 bits).

#[inline(always)]
fn load_u32_le(b: &[u8], offset: usize) -> u32 {
    (b[offset] as u32)
        | ((b[offset + 1] as u32) << 8)
        | ((b[offset + 2] as u32) << 16)
        | ((b[offset + 3] as u32) << 24)
}

#[inline(always)]
fn store_u32_le(out: &mut [u8], offset: usize, v: u32) {
    out[offset] = (v & 0xff) as u8;
    out[offset + 1] = ((v >> 8) & 0xff) as u8;
    out[offset + 2] = ((v >> 16) & 0xff) as u8;
    out[offset + 3] = ((v >> 24) & 0xff) as u8;
}

pub struct Poly1305 {
    r: [u32; 5],
    h: [u32; 5],
    pad: [u32; 4],
    buf: [u8; 16],
    buf_len: usize,
}

impl Poly1305 {
    pub fn new(key: &[u8; 32]) -> Self {
        // Clamp r according to RFC 8439 Section 2.5 and split into 26-bit limbs.
        let t0 = load_u32_le(key, 0);
        let t1 = load_u32_le(key, 4);
        let t2 = load_u32_le(key, 8);
        let t3 = load_u32_le(key, 12);

        let r0 = t0 & 0x03ff_ffff;
        let r1 = ((t0 >> 26) | (t1 << 6)) & 0x03ff_ff03;
        let r2 = ((t1 >> 20) | (t2 << 12)) & 0x03ff_c0ff;
        let r3 = ((t2 >> 14) | (t3 << 18)) & 0x03f0_3fff;
        let r4 = (t3 >> 8) & 0x000f_ffff;

        let pad = [
            load_u32_le(key, 16),
            load_u32_le(key, 20),
            load_u32_le(key, 24),
            load_u32_le(key, 28),
        ];

        Self {
            r: [r0, r1, r2, r3, r4],
            h: [0u32; 5],
            pad,
            buf: [0u8; 16],
            buf_len: 0,
        }
    }

    fn process_block(&mut self, block: &[u8; 16], hibit: u32) {
        let r0 = self.r[0] as u64;
        let r1 = self.r[1] as u64;
        let r2 = self.r[2] as u64;
        let r3 = self.r[3] as u64;
        let r4 = self.r[4] as u64;

        let s1 = r1 * 5;
        let s2 = r2 * 5;
        let s3 = r3 * 5;
        let s4 = r4 * 5;

        let t0 = load_u32_le(block, 0);
        let t1 = load_u32_le(block, 4);
        let t2 = load_u32_le(block, 8);
        let t3 = load_u32_le(block, 12);

        let h0 = (self.h[0] + (t0 & 0x03ff_ffff)) as u64;
        let h1 = (self.h[1] + (((t0 >> 26) | (t1 << 6)) & 0x03ff_ffff)) as u64;
        let h2 = (self.h[2] + (((t1 >> 20) | (t2 << 12)) & 0x03ff_ffff)) as u64;
        let h3 = (self.h[3] + (((t2 >> 14) | (t3 << 18)) & 0x03ff_ffff)) as u64;
        let h4 = (self.h[4] + ((t3 >> 8) | hibit)) as u64;

        // h = (h * r) mod (2^130 - 5)
        let d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1;
        let mut d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2;
        let mut d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3;
        let mut d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4;
        let mut d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0;

        // Partial carry propagation
        let mut c = (d0 >> 26) as u32;
        let mut n0 = (d0 as u32) & 0x03ff_ffff;
        d1 += c as u64;
        c = (d1 >> 26) as u32;
        let mut n1 = (d1 as u32) & 0x03ff_ffff;
        d2 += c as u64;
        c = (d2 >> 26) as u32;
        let n2 = (d2 as u32) & 0x03ff_ffff;
        d3 += c as u64;
        c = (d3 >> 26) as u32;
        let n3 = (d3 as u32) & 0x03ff_ffff;
        d4 += c as u64;
        c = (d4 >> 26) as u32;
        let n4 = (d4 as u32) & 0x03ff_ffff;

        n0 += c * 5;
        c = n0 >> 26;
        n0 &= 0x03ff_ffff;
        n1 += c;

        self.h = [n0, n1, n2, n3, n4];
    }

    pub fn update(&mut self, data: &[u8]) {
        let mut offset = 0usize;
        let len = data.len();

        if self.buf_len > 0 {
            let need = 16 - self.buf_len;
            let take = if len < need { len } else { need };
            let mut i = 0usize;
            while i < take {
                self.buf[self.buf_len + i] = data[i];
                i += 1;
            }
            self.buf_len += take;
            offset += take;

            if self.buf_len == 16 {
                let blk = self.buf;
                self.process_block(&blk, 1u32 << 24);
                self.buf_len = 0;
            }
        }

        while offset + 16 <= len {
            let mut blk = [0u8; 16];
            let mut i = 0usize;
            while i < 16 {
                blk[i] = data[offset + i];
                i += 1;
            }
            self.process_block(&blk, 1u32 << 24);
            offset += 16;
        }

        if offset < len {
            let rem = len - offset;
            let mut i = 0usize;
            while i < rem {
                self.buf[i] = data[offset + i];
                i += 1;
            }
            self.buf_len = rem;
        }
    }

    /// Pads the Poly1305 stream with zero bytes up to the next 16-byte boundary (RFC 8439 Section 2.8).
    pub fn pad16(&mut self) {
        if self.buf_len > 0 {
            let zeros = [0u8; 16];
            let pad_len = 16 - self.buf_len;
            self.update(&zeros[..pad_len]);
        }
    }

    pub fn finalize(mut self) -> [u8; 16] {
        if self.buf_len > 0 {
            let mut blk = [0u8; 16];
            let mut i = 0usize;
            while i < self.buf_len {
                blk[i] = self.buf[i];
                i += 1;
            }
            blk[self.buf_len] = 1;
            self.process_block(&blk, 0);
        }

        // Full carry chain
        let mut h0 = self.h[0];
        let mut h1 = self.h[1];
        let mut h2 = self.h[2];
        let mut h3 = self.h[3];
        let mut h4 = self.h[4];

        let mut c = h1 >> 26;
        h1 &= 0x03ff_ffff;
        h2 += c;
        c = h2 >> 26;
        h2 &= 0x03ff_ffff;
        h3 += c;
        c = h3 >> 26;
        h3 &= 0x03ff_ffff;
        h4 += c;
        c = h4 >> 26;
        h4 &= 0x03ff_ffff;
        h0 += c * 5;
        c = h0 >> 26;
        h0 &= 0x03ff_ffff;
        h1 += c;

        // Compute h + 5 - 2^130 to conditionally reduce modulo 2^130 - 5
        let mut g0 = h0.wrapping_add(5);
        c = g0 >> 26;
        g0 &= 0x03ff_ffff;
        let mut g1 = h1.wrapping_add(c);
        c = g1 >> 26;
        g1 &= 0x03ff_ffff;
        let mut g2 = h2.wrapping_add(c);
        c = g2 >> 26;
        g2 &= 0x03ff_ffff;
        let mut g3 = h3.wrapping_add(c);
        c = g3 >> 26;
        g3 &= 0x03ff_ffff;
        let g4 = h4.wrapping_add(c).wrapping_sub(1u32 << 26);

        // Select h if h < p (g4 bit 31 is 1), else select g
        let mask = (g4 >> 31).wrapping_sub(1);
        let nmask = !mask;
        h0 = (h0 & nmask) | (g0 & mask);
        h1 = (h1 & nmask) | (g1 & mask);
        h2 = (h2 & nmask) | (g2 & mask);
        h3 = (h3 & nmask) | (g3 & mask);
        h4 = (h4 & nmask) | (g4 & mask);

        // Repack into 4 x 32-bit words
        let f0 = ((h0) | (h1 << 26)) as u64 + self.pad[0] as u64;
        let f1 = (((h1 >> 6) | (h2 << 20)) as u64) + self.pad[1] as u64 + (f0 >> 32);
        let f2 = (((h2 >> 12) | (h3 << 14)) as u64) + self.pad[2] as u64 + (f1 >> 32);
        let f3 = (((h3 >> 18) | (h4 << 8)) as u64) + self.pad[3] as u64 + (f2 >> 32);

        let mut tag = [0u8; 16];
        store_u32_le(&mut tag, 0, f0 as u32);
        store_u32_le(&mut tag, 4, f1 as u32);
        store_u32_le(&mut tag, 8, f2 as u32);
        store_u32_le(&mut tag, 12, f3 as u32);
        tag
    }
}

pub fn constant_time_eq_16(a: &[u8; 16], b: &[u8; 16]) -> bool {
    let mut diff = 0u8;
    let mut i = 0usize;
    while i < 16 {
        diff |= a[i] ^ b[i];
        i += 1;
    }
    diff == 0
}
