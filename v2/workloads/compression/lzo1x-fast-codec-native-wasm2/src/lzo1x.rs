pub const D_BITS: usize = 14;
pub const D_SIZE: usize = 1 << D_BITS; // 16384-entry hash table
pub const D_MASK: u32 = (D_SIZE as u32) - 1;

pub const M1_MAX_OFFSET: usize = 0x0C00; // 3072
pub const M2_MAX_OFFSET: usize = 0x0800; // 2048
pub const M3_MAX_OFFSET: usize = 0x4000; // 16384
pub const M4_MAX_OFFSET: usize = 0xBFFF; // 49151

pub struct LzoStats {
    pub m1_count: u32,
    pub m2_count: u32,
    pub m3_count: u32,
    pub m4_count: u32,
    pub lit_runs: u32,
}

impl LzoStats {
    pub const fn new() -> Self {
        Self {
            m1_count: 0,
            m2_count: 0,
            m3_count: 0,
            m4_count: 0,
            lit_runs: 0,
        }
    }
}

#[inline(always)]
fn read_u32_le(buf: &[u8], idx: usize) -> u32 {
    (buf[idx] as u32)
        | ((buf[idx + 1] as u32) << 8)
        | ((buf[idx + 2] as u32) << 16)
        | ((buf[idx + 3] as u32) << 24)
}

#[inline(always)]
fn lzo_hash3(buf: &[u8], idx: usize) -> usize {
    let v = (buf[idx] as u32)
        | ((buf[idx + 1] as u32) << 8)
        | ((buf[idx + 2] as u32) << 16);
    (((v.wrapping_mul(0x1824429D)) >> (32 - D_BITS)) & D_MASK) as usize
}

fn emit_literal_run(
    src: &[u8],
    lit_start: usize,
    t: usize,
    out: &mut [u8],
    op: &mut usize,
    is_initial: bool,
    stats: &mut LzoStats,
) -> bool {
    if t == 0 {
        return true;
    }
    stats.lit_runs += 1;

    if is_initial && t <= 238 {
        if *op >= out.len() {
            return false;
        }
        out[*op] = (17 + t) as u8;
        *op += 1;
    } else if t <= 3 {
        // Piggyback 1..3 trailing literals in the previous match's last byte
        if *op < 2 {
            return false;
        }
        out[*op - 2] |= t as u8;
    } else if t <= 18 {
        if *op >= out.len() {
            return false;
        }
        out[*op] = (t - 3) as u8;
        *op += 1;
    } else {
        let mut tt = t - 18;
        if *op >= out.len() {
            return false;
        }
        out[*op] = 0;
        *op += 1;
        while tt > 255 {
            tt -= 255;
            if *op >= out.len() {
                return false;
            }
            out[*op] = 0;
            *op += 1;
        }
        if *op >= out.len() {
            return false;
        }
        out[*op] = tt as u8;
        *op += 1;
    }

    if *op + t > out.len() {
        return false;
    }
    let mut i = 0;
    while i < t {
        out[*op + i] = src[lit_start + i];
        i += 1;
    }
    *op += t;
    true
}

pub fn lzo1x_1_compress(
    src: &[u8],
    out: &mut [u8],
    dict: &mut [u32; D_SIZE],
    stats: &mut LzoStats,
) -> Option<usize> {
    let mut i = 0;
    while i < D_SIZE {
        dict[i] = 0;
        i += 1;
    }

    let in_len = src.len();
    let mut op = 0usize;

    if in_len == 0 {
        if out.len() < 3 {
            return None;
        }
        out[0] = 17;
        out[1] = 0;
        out[2] = 0;
        return Some(3);
    }

    let mut ip: usize;
    let mut ii = 0usize;
    let mut first_lit = true;

    if in_len > 20 {
        ip = 4;
        while ip + 4 <= in_len {
            let dv = read_u32_le(src, ip);
            let h = lzo_hash3(src, ip);
            let m_pos = dict[h] as usize;
            dict[h] = ip as u32;

            let m_off = ip.wrapping_sub(m_pos);
            let valid_off = m_pos < ip
                && m_off >= 1
                && m_off <= M4_MAX_OFFSET
                && read_u32_le(src, m_pos) == dv;

            if !valid_off {
                // Step acceleration on long literal stretches (LZO1X-1 signature behavior)
                ip += 1 + ((ip - ii) >> 5);
                continue;
            }

            let mut m_len = 4usize;
            while ip + m_len < in_len && src[m_pos + m_len] == src[ip + m_len] {
                m_len += 1;
            }

            // Flush preceding literals
            let lit = ip - ii;
            if lit > 0 {
                if !emit_literal_run(src, ii, lit, out, &mut op, first_lit, stats) {
                    return None;
                }
            }

            // Encode match token (M2, M3, or M4)
            if m_off <= M2_MAX_OFFSET && m_len <= 8 {
                let off = m_off - 1;
                if op + 2 > out.len() {
                    return None;
                }
                out[op] = (((m_len - 1) << 5) | ((off & 7) << 2)) as u8;
                out[op + 1] = (off >> 3) as u8;
                op += 2;
                stats.m2_count += 1;
            } else if m_off <= M3_MAX_OFFSET {
                let off = m_off - 1;
                if m_len <= 33 {
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = (32 | (m_len - 2)) as u8;
                    op += 1;
                } else {
                    let mut ll = m_len - 33;
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = 32;
                    op += 1;
                    while ll > 255 {
                        ll -= 255;
                        if op + 1 > out.len() {
                            return None;
                        }
                        out[op] = 0;
                        op += 1;
                    }
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = ll as u8;
                    op += 1;
                }
                if op + 2 > out.len() {
                    return None;
                }
                out[op] = ((off & 63) << 2) as u8;
                out[op + 1] = (off >> 6) as u8;
                op += 2;
                stats.m3_count += 1;
            } else {
                let off = m_off - 0x4000;
                let h_bit = (off & 0x4000) >> 11;
                if m_len <= 9 {
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = (16 | h_bit | (m_len - 2)) as u8;
                    op += 1;
                } else {
                    let mut ll = m_len - 9;
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = (16 | h_bit) as u8;
                    op += 1;
                    while ll > 255 {
                        ll -= 255;
                        if op + 1 > out.len() {
                            return None;
                        }
                        out[op] = 0;
                        op += 1;
                    }
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = ll as u8;
                    op += 1;
                }
                if op + 2 > out.len() {
                    return None;
                }
                out[op] = ((off & 63) << 2) as u8;
                out[op + 1] = (off >> 6) as u8;
                op += 2;
                stats.m4_count += 1;
            }

            ip += m_len;
            ii = ip;
            first_lit = false;

            // Update hash for the last two positions inside the match if safe
            if ip + 4 <= in_len && ip >= 2 {
                let h1 = lzo_hash3(src, ip - 2);
                dict[h1] = (ip - 2) as u32;
                let h2 = lzo_hash3(src, ip - 1);
                dict[h2] = (ip - 1) as u32;
            }

            // Optional M1 probe right after a literal run isn't applicable here since ii == ip,
            // UNLESS we check 3-byte M1 match when next bytes match at distance 2049..3072!
            // Wait: M1 can also occur after a literal run >= 4! So if we allow 3-byte match
            // in 2049..3072 when ip - ii >= 4, let's check that inside the non-match branch below!
        }
    }

    // Flush final trailing literals
    let rem = in_len - ii;
    if rem > 0 {
        if !emit_literal_run(src, ii, rem, out, &mut op, first_lit, stats) {
            return None;
        }
    }

    // Emit LZO1X EOF marker: 17, 0, 0
    if op + 3 > out.len() {
        return None;
    }
    out[op] = 17;
    out[op + 1] = 0;
    out[op + 2] = 0;
    op += 3;
    Some(op)
}

pub fn lzo1x_1_compress_with_m1(
    src: &[u8],
    out: &mut [u8],
    dict: &mut [u32; D_SIZE],
    stats: &mut LzoStats,
) -> Option<usize> {
    let mut i = 0;
    while i < D_SIZE {
        dict[i] = 0;
        i += 1;
    }

    let in_len = src.len();
    let mut op = 0usize;
    if in_len <= 20 {
        return lzo1x_1_compress(src, out, dict, stats);
    }

    let mut ip = 4usize;
    let mut ii = 0usize;
    let mut first_lit = true;

    while ip + 4 <= in_len {
        let dv = read_u32_le(src, ip);
        let h = lzo_hash3(src, ip);
        let m_pos = dict[h] as usize;
        dict[h] = ip as u32;

        let m_off = ip.wrapping_sub(m_pos);
        let full4 = m_pos < ip && m_off >= 1 && m_off <= M4_MAX_OFFSET && read_u32_le(src, m_pos) == dv;

        // Check for exact 3-byte M1 match right after a >= 4-byte literal run!
        let m1_ok = !full4
            && (ip - ii >= 4)
            && m_pos < ip
            && m_off > M2_MAX_OFFSET
            && m_off <= M1_MAX_OFFSET
            && src[m_pos] == src[ip]
            && src[m_pos + 1] == src[ip + 1]
            && src[m_pos + 2] == src[ip + 2];

        if !full4 && !m1_ok {
            ip += 1 + ((ip - ii) >> 5);
            continue;
        }

        let lit = ip - ii;
        if lit > 0 {
            if !emit_literal_run(src, ii, lit, out, &mut op, first_lit, stats) {
                return None;
            }
        }

        if m1_ok {
            // Emit M1 3-byte match (dist in 2049..3072)
            let off = m_off - M2_MAX_OFFSET - 1; // 0..1023
            if op + 2 > out.len() {
                return None;
            }
            out[op] = ((off & 3) << 2) as u8;
            out[op + 1] = (off >> 2) as u8;
            op += 2;
            stats.m1_count += 1;
            ip += 3;
            ii = ip;
            first_lit = false;
            continue;
        }

        let mut m_len = 4usize;
        while ip + m_len < in_len && src[m_pos + m_len] == src[ip + m_len] {
            m_len += 1;
        }

        if m_off <= M2_MAX_OFFSET && m_len <= 8 {
            let off = m_off - 1;
            if op + 2 > out.len() {
                return None;
            }
            out[op] = (((m_len - 1) << 5) | ((off & 7) << 2)) as u8;
            out[op + 1] = (off >> 3) as u8;
            op += 2;
            stats.m2_count += 1;
        } else if m_off <= M3_MAX_OFFSET {
            let off = m_off - 1;
            if m_len <= 33 {
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = (32 | (m_len - 2)) as u8;
                op += 1;
            } else {
                let mut ll = m_len - 33;
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = 32;
                op += 1;
                while ll > 255 {
                    ll -= 255;
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = 0;
                    op += 1;
                }
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = ll as u8;
                op += 1;
            }
            if op + 2 > out.len() {
                return None;
            }
            out[op] = ((off & 63) << 2) as u8;
            out[op + 1] = (off >> 6) as u8;
            op += 2;
            stats.m3_count += 1;
        } else {
            let off = m_off - 0x4000;
            let h_bit = (off & 0x4000) >> 11;
            if m_len <= 9 {
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = (16 | h_bit | (m_len - 2)) as u8;
                op += 1;
            } else {
                let mut ll = m_len - 9;
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = (16 | h_bit) as u8;
                op += 1;
                while ll > 255 {
                    ll -= 255;
                    if op + 1 > out.len() {
                        return None;
                    }
                    out[op] = 0;
                    op += 1;
                }
                if op + 1 > out.len() {
                    return None;
                }
                out[op] = ll as u8;
                op += 1;
            }
            if op + 2 > out.len() {
                return None;
            }
            out[op] = ((off & 63) << 2) as u8;
            out[op + 1] = (off >> 6) as u8;
            op += 2;
            stats.m4_count += 1;
        }

        ip += m_len;
        ii = ip;
        first_lit = false;

        if ip + 4 <= in_len && ip >= 2 {
            let h1 = lzo_hash3(src, ip - 2);
            dict[h1] = (ip - 2) as u32;
            let h2 = lzo_hash3(src, ip - 1);
            dict[h2] = (ip - 1) as u32;
        }
    }

    let rem = in_len - ii;
    if rem > 0 {
        if !emit_literal_run(src, ii, rem, out, &mut op, first_lit, stats) {
            return None;
        }
    }

    if op + 3 > out.len() {
        return None;
    }
    out[op] = 17;
    out[op + 1] = 0;
    out[op + 2] = 0;
    op += 3;
    Some(op)
}

#[derive(Copy, Clone, PartialEq)]
enum State {
    Main,
    FirstLit,
    MatchNext(usize),
}

pub fn lzo1x_decompress_safe(src: &[u8], out: &mut [u8]) -> Option<usize> {
    let in_len = src.len();
    let out_cap = out.len();
    let mut ip = 0usize;
    let mut op = 0usize;

    if in_len < 3 {
        return None;
    }

    let mut state = State::Main;
    let mut t: usize;

    if src[0] > 17 {
        t = (src[0] as usize) - 17;
        ip = 1;
        if t < 4 {
            state = State::MatchNext(t);
        } else {
            if ip + t > in_len || op + t > out_cap {
                return None;
            }
            let mut k = 0;
            while k < t {
                out[op + k] = src[ip + k];
                k += 1;
            }
            op += t;
            ip += t;
            state = State::FirstLit;
        }
    }

    loop {
        match state {
            State::MatchNext(lit_n) => {
                if ip + lit_n > in_len || op + lit_n > out_cap {
                    return None;
                }
                let mut k = 0;
                while k < lit_n {
                    out[op + k] = src[ip + k];
                    k += 1;
                }
                op += lit_n;
                ip += lit_n;
                state = State::Main;
                continue;
            }
            State::Main => {
                if ip >= in_len {
                    return None;
                }
                t = src[ip] as usize;
                ip += 1;
                if t < 16 {
                    if t == 0 {
                        while ip < in_len && src[ip] == 0 {
                            t += 255;
                            ip += 1;
                        }
                        if ip >= in_len {
                            return None;
                        }
                        t += 15 + (src[ip] as usize);
                        ip += 1;
                    }
                    let lit_len = t + 3;
                    if ip + lit_len > in_len || op + lit_len > out_cap {
                        return None;
                    }
                    let mut k = 0;
                    while k < lit_len {
                        out[op + k] = src[ip + k];
                        k += 1;
                    }
                    op += lit_len;
                    ip += lit_len;
                    state = State::FirstLit;
                    continue;
                }
            }
            State::FirstLit => {
                if ip >= in_len {
                    return None;
                }
                t = src[ip] as usize;
                ip += 1;
                if t < 16 {
                    // M1 match (dist 2049..3072, len 3)
                    if ip >= in_len {
                        return None;
                    }
                    let dist = M2_MAX_OFFSET + 1 + (t >> 2) + ((src[ip] as usize) << 2);
                    ip += 1;
                    if dist > op || op + 3 > out_cap {
                        return None;
                    }
                    let m_pos = op - dist;
                    out[op] = out[m_pos];
                    out[op + 1] = out[m_pos + 1];
                    out[op + 2] = out[m_pos + 2];
                    op += 3;
                    let trailing = t & 3;
                    state = if trailing == 0 {
                        State::Main
                    } else {
                        State::MatchNext(trailing)
                    };
                    continue;
                }
            }
        }

        // Decode M2 / M3 / M4 match (t >= 16)
        let m_len: usize;
        let dist: usize;
        let trailing: usize;

        if t >= 64 {
            // M2
            if ip >= in_len {
                return None;
            }
            dist = 1 + ((t >> 2) & 7) + ((src[ip] as usize) << 3);
            ip += 1;
            m_len = (t >> 5) + 1;
            trailing = t & 3;
        } else if t >= 32 {
            // M3
            t &= 31;
            if t == 0 {
                while ip < in_len && src[ip] == 0 {
                    t += 255;
                    ip += 1;
                }
                if ip >= in_len {
                    return None;
                }
                t += 31 + (src[ip] as usize);
                ip += 1;
            }
            if ip + 2 > in_len {
                return None;
            }
            let b0 = src[ip] as usize;
            let b1 = src[ip + 1] as usize;
            ip += 2;
            dist = 1 + (b0 >> 2) + (b1 << 6);
            m_len = t + 2;
            trailing = b0 & 3;
        } else if t >= 16 {
            // M4 or EOF
            let h_bit = (t & 8) << 11;
            t &= 7;
            if t == 0 {
                while ip < in_len && src[ip] == 0 {
                    t += 255;
                    ip += 1;
                }
                if ip >= in_len {
                    return None;
                }
                t += 7 + (src[ip] as usize);
                ip += 1;
            }
            if ip + 2 > in_len {
                return None;
            }
            let b0 = src[ip] as usize;
            let b1 = src[ip + 1] as usize;
            ip += 2;
            let off = h_bit + (b0 >> 2) + (b1 << 6);
            if off == 0 {
                // EOF marker reached
                return if ip == in_len { Some(op) } else { None };
            }
            dist = off + 0x4000;
            m_len = t + 2;
            trailing = b0 & 3;
        } else {
            return None;
        }

        if dist > op || op + m_len > out_cap {
            return None;
        }
        // Overlapping byte-by-byte match copy
        let m_pos = op - dist;
        let mut k = 0;
        while k < m_len {
            out[op + k] = out[m_pos + k];
            k += 1;
        }
        op += m_len;

        state = if trailing == 0 {
            State::Main
        } else {
            State::MatchNext(trailing)
        };
    }
}
