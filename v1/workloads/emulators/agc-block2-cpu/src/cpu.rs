pub const ERASABLE_WORDS: usize = 2048; // 8 banks * 256 words
pub const ROPE_WORDS: usize = 36 * 1024; // 36 banks * 1024 words
pub const IO_CHANNELS: usize = 512;

pub const MASK15: u16 = 0o77777;
pub const MASK16: u16 = 0o177777;
pub const PLUS_ZERO: u16 = 0o00000;
pub const MINUS_ZERO: u16 = 0o77777;

#[inline]
pub fn ones_comp15(v: u16) -> u16 {
    (!v) & MASK15
}

#[inline]
pub fn ones_comp16(v: u16) -> u16 {
    (!v) & MASK16
}

#[inline]
pub fn sign_extend_15_to_16(v15: u16) -> u16 {
    let v = v15 & MASK15;
    if (v & 0o40000) != 0 {
        v | 0o100000
    } else {
        v
    }
}

#[inline]
pub fn add15(a: u16, b: u16) -> u16 {
    let sum = (a & MASK15) as u32 + (b & MASK15) as u32;
    let folded = (sum & 0o77777) + (sum >> 15);
    let res = ((folded & 0o77777) + (folded >> 15)) as u16;
    res & MASK15
}

#[inline]
pub fn add16(a: u16, b: u16) -> u16 {
    let sum = (a & MASK16) as u32 + (b & MASK16) as u32;
    let folded = (sum & 0o177777) + (sum >> 16);
    let res = ((folded & 0o177777) + (folded >> 16)) as u16;
    res & MASK16
}

#[inline]
pub fn has_overflow16(v16: u16) -> bool {
    let s1 = (v16 >> 14) & 1;
    let s2 = (v16 >> 15) & 1;
    s1 != s2
}

#[inline]
pub fn overflow_correct(v16: u16) -> u16 {
    let s1 = (v16 >> 14) & 1;
    let s2 = (v16 >> 15) & 1;
    match (s2, s1) {
        (0, 1) => 0o00001,  // +1 in 16-bit
        (1, 0) => 0o177776, // -1 in 16-bit
        _ => sign_extend_15_to_16(v16 & MASK15),
    }
}

#[inline]
pub fn agc_to_i32_15(v15: u16) -> i32 {
    let v = v15 & MASK15;
    if (v & 0o40000) != 0 {
        -(((ones_comp15(v)) & 0o37777) as i32)
    } else {
        (v & 0o37777) as i32
    }
}

#[inline]
pub fn i32_to_agc15(x: i32) -> u16 {
    if x < 0 {
        let mag = ((-x) as u16) & 0o37777;
        ones_comp15(mag)
    } else {
        (x as u16) & 0o37777
    }
}

/// 28-bit double-precision (high 14-bit mag + sign, low 14-bit mag + sign) to signed i32.
#[inline]
pub fn dp_to_i32(hi: u16, lo: u16) -> i32 {
    let h_neg = (hi & 0o40000) != 0;
    let h_mag = if h_neg { ones_comp15(hi) } else { hi } & 0o37777;
    let l_neg = (lo & 0o40000) != 0;
    let l_mag = if l_neg { ones_comp15(lo) } else { lo } & 0o37777;
    let h_val = if h_neg { -(h_mag as i32) } else { h_mag as i32 };
    let l_val = if l_neg { -(l_mag as i32) } else { l_mag as i32 };
    (h_val << 14) + l_val
}

#[inline]
pub fn i32_to_dp(val: i32) -> (u16, u16) {
    if val == 0 {
        return (PLUS_ZERO, PLUS_ZERO);
    }
    let neg = val < 0;
    let mag = if neg { (-val) as u32 } else { val as u32 };
    let hi_mag = ((mag >> 14) & 0o37777) as u16;
    let lo_mag = (mag & 0o37777) as u16;
    if neg {
        (ones_comp15(hi_mag), ones_comp15(lo_mag))
    } else {
        (hi_mag, lo_mag)
    }
}

pub struct AgcCpu {
    pub erasable: [u16; ERASABLE_WORDS],
    pub rope: [u16; ROPE_WORDS],
    pub io: [u16; IO_CHANNELS],

    // Central registers
    pub a: u16,  // 16-bit accumulator
    pub l: u16,  // 15-bit lower product/return
    pub q: u16,  // 16-bit return address / quotient
    pub eb: u16, // Erasable bank (bits 10..8)
    pub fb: u16, // Fixed bank (bits 14..10)
    pub z: u16,  // 12-bit program counter
    pub extend: bool,
    pub index_val: u16,
    pub halted: bool,
    pub cycles: u64,
    pub interpretive_calls: u32,
}

impl AgcCpu {
    pub const fn new() -> Self {
        Self {
            erasable: [0; ERASABLE_WORDS],
            rope: [0; ROPE_WORDS],
            io: [0; IO_CHANNELS],
            a: 0,
            l: 0,
            q: 0,
            eb: 0,
            fb: 0,
            z: 0o4000,
            extend: false,
            index_val: 0,
            halted: false,
            cycles: 0,
            interpretive_calls: 0,
        }
    }

    pub fn reset_execution(&mut self) {
        self.erasable.fill(0);
        self.io.fill(0);
        self.a = 0;
        self.l = 0;
        self.q = 0;
        self.eb = 0;
        self.fb = 0;
        self.z = 0o4000;
        self.extend = false;
        self.index_val = 0;
        self.halted = false;
        self.cycles = 0;
        self.interpretive_calls = 0;
    }

    #[inline]
    fn resolve_erasable_idx(&self, addr12: u16) -> usize {
        let a = (addr12 & 0o1777) as usize;
        if a < 0o1400 {
            a
        } else {
            let bank = ((self.eb >> 8) & 0o7) as usize;
            bank * 256 + (a - 0o1400)
        }
    }

    #[inline]
    fn resolve_fixed_idx(&self, addr12: u16) -> usize {
        let a = (addr12 & 0o7777) as usize;
        if a < 0o4000 {
            let mut fbank = ((self.fb >> 10) & 0o37) as usize;
            let superbank = ((self.io[7] >> 4) & 0o7) as usize;
            if fbank >= 0o30 && superbank >= 4 {
                fbank += 0o10;
            }
            if fbank >= 36 {
                fbank %= 36;
            }
            fbank * 1024 + (a - 0o2000)
        } else if a < 0o6000 {
            2 * 1024 + (a - 0o4000)
        } else {
            3 * 1024 + (a - 0o6000)
        }
    }

    pub fn read_word(&self, addr12: u16) -> u16 {
        let addr = addr12 & 0o7777;
        match addr {
            0o0000 => self.a & MASK15,
            0o0001 => self.l & MASK15,
            0o0002 => self.q & MASK15,
            0o0003 => self.eb & 0o03400,
            0o0004 => self.fb & 0o76000,
            0o0005 => self.z & 0o7777,
            0o0006 => (self.fb & 0o76000) | ((self.eb >> 8) & 0o7),
            0o0007 => PLUS_ZERO,
            0o0010..=0o1777 => self.erasable[self.resolve_erasable_idx(addr)] & MASK15,
            _ => self.rope[self.resolve_fixed_idx(addr)] & MASK15,
        }
    }

    pub fn read_word16(&self, addr12: u16) -> u16 {
        let addr = addr12 & 0o7777;
        match addr {
            0o0000 => self.a,
            0o0002 => self.q,
            _ => sign_extend_15_to_16(self.read_word(addr)),
        }
    }

    pub fn write_word(&mut self, addr12: u16, val16: u16) {
        let addr = addr12 & 0o7777;
        let v15 = val16 & MASK15;
        match addr {
            0o0000 => self.a = val16 & MASK16,
            0o0001 => self.l = v15,
            0o0002 => self.q = val16 & MASK16,
            0o0003 => self.eb = v15 & 0o03400,
            0o0004 => self.fb = v15 & 0o76000,
            0o0005 => self.z = v15 & 0o7777,
            0o0006 => {
                self.fb = v15 & 0o76000;
                self.eb = (v15 & 0o7) << 8;
            }
            0o0007 => {}
            0o0020 => {
                // CYR: cycle right 1 bit (bit 0 -> bit 14)
                let rotated = ((v15 >> 1) | ((v15 & 1) << 14)) & MASK15;
                self.erasable[0o20] = rotated;
            }
            0o0021 => {
                // SR: arithmetic shift right 1 bit (preserve bit 14)
                let shifted = ((v15 >> 1) | (v15 & 0o40000)) & MASK15;
                self.erasable[0o21] = shifted;
            }
            0o0022 => {
                // CYL: cycle left 1 bit (bit 14 -> bit 0)
                let rotated = ((v15 << 1) | (v15 >> 14)) & MASK15;
                self.erasable[0o22] = rotated;
            }
            0o0023 => {
                // EDOP: shift right 7 bits (bits 13..7 -> bits 6..0)
                self.erasable[0o23] = (v15 >> 7) & 0o177;
            }
            0o0010..=0o1777 => {
                let idx = self.resolve_erasable_idx(addr);
                self.erasable[idx] = v15;
            }
            _ => {
                // Rope ROM is read-only
            }
        }
    }

    pub fn read_io(&self, ch: u16) -> u16 {
        let c = (ch & 0o777) as usize;
        match c {
            1 => self.l & MASK15,
            2 => self.q & MASK15,
            _ => self.io[c] & MASK15,
        }
    }

    pub fn write_io(&mut self, ch: u16, val: u16) {
        let c = (ch & 0o777) as usize;
        let v = val & MASK15;
        if c == 1 {
            self.l = v;
        } else if c == 2 {
            self.q = sign_extend_15_to_16(v);
        } else {
            self.io[c] = v;
        }
    }

    pub fn step(&mut self) {
        if self.halted {
            return;
        }
        let pc = self.z & 0o7777;
        let raw_insn = self.read_word(pc);
        self.z = (pc + 1) & 0o7777;

        let insn = if self.index_val != 0 {
            let eff = add15(raw_insn, self.index_val);
            self.index_val = 0;
            eff
        } else {
            raw_insn
        };

        let op = (insn >> 12) & 0o7;
        let quarter = (insn >> 10) & 0o3;
        let addr12 = insn & 0o7777;
        let addr10 = insn & 0o1777;
        let io_ch = insn & 0o777;

        self.cycles += 1;

        if !self.extend {
            match op {
                0o0 => {
                    // TC K (0o00006 is EXTEND; 0o00004 is INHINT/etc; 0o00003 is RELINT; 0o00002 is RETURN)
                    if addr12 == 0o00006 {
                        self.extend = true;
                    } else if addr12 == 0o00002 {
                        // RETURN via Q
                        self.z = self.q & 0o7777;
                    } else if addr12 == 0o00000 {
                        // TC 0: XX / halt marker in our ROM harness
                        self.halted = true;
                    } else if addr12 == 0o07777 {
                        // Interpretive VM call sentinel
                        crate::interpretive::run_interpretive(self);
                        self.interpretive_calls += 1;
                    } else {
                        self.q = sign_extend_15_to_16(self.z);
                        self.z = addr12;
                    }
                }
                0o1 => {
                    if quarter == 0 {
                        // CCS K: Count, Compare, and Skip (4-way branch on ones-complement K)
                        let v = self.read_word(addr10);
                        if v == PLUS_ZERO {
                            self.a = PLUS_ZERO;
                            self.z = (self.z + 1) & 0o7777;
                        } else if v == MINUS_ZERO {
                            self.a = PLUS_ZERO;
                            self.z = (self.z + 3) & 0o7777;
                        } else if (v & 0o40000) == 0 {
                            // > +0: A = v - 1, no skip
                            self.a = sign_extend_15_to_16(v - 1);
                        } else {
                            // < -0: A = (~v) - 1, skip 2
                            let mag = ones_comp15(v);
                            self.a = sign_extend_15_to_16(mag - 1);
                            self.z = (self.z + 2) & 0o7777;
                        }
                    } else {
                        // TCF K (Fixed memory transfer)
                        self.z = addr12;
                    }
                }
                0o2 => {
                    match quarter {
                        0 => {
                            // DAS K (Double-precision Add to Storage: (K, K+1) += (A, L))
                            let k = addr10;
                            let k1 = (k + 1) & 0o1777;
                            let lo_sum = add15(self.l, self.read_word(k1));
                            let raw_lo = (self.l & MASK15) as u32 + (self.read_word(k1) & MASK15) as u32;
                            let carry_hi = if raw_lo >= 0o100000 { 1u16 } else { 0u16 };
                            let hi_a = overflow_correct(self.a) & MASK15;
                            let mut hi_sum = add15(hi_a, self.read_word(k));
                            if carry_hi != 0 {
                                hi_sum = add15(hi_sum, 1);
                            }
                            self.write_word(k, sign_extend_15_to_16(hi_sum));
                            self.write_word(k1, sign_extend_15_to_16(lo_sum));
                            self.a = PLUS_ZERO;
                            self.l = PLUS_ZERO;
                        }
                        1 => {
                            // LXCH K
                            let old_k = self.read_word(addr10);
                            self.write_word(addr10, sign_extend_15_to_16(self.l));
                            self.l = old_k;
                        }
                        2 => {
                            // INCR K
                            let old_k = self.read_word(addr10);
                            let inc = add15(old_k, 1);
                            self.write_word(addr10, sign_extend_15_to_16(inc));
                        }
                        _ => {
                            // ADS K
                            let old_k = self.read_word16(addr10);
                            let sum = add16(self.a, old_k);
                            self.a = sum;
                            let stored = if has_overflow16(sum) {
                                overflow_correct(sum)
                            } else {
                                sum
                            };
                            self.write_word(addr10, stored);
                        }
                    }
                }
                0o3 => {
                    // CA K
                    let v = self.read_word16(addr12);
                    self.a = v;
                }
                0o4 => {
                    // CS K
                    let v = self.read_word16(addr12);
                    self.a = ones_comp16(v);
                }
                0o5 => {
                    match quarter {
                        0 => {
                            // INDEX K (in erasable)
                            self.index_val = self.read_word(addr10);
                        }
                        1 => {
                            // DXCH K
                            let k = addr10;
                            let k1 = (k + 1) & 0o1777;
                            let mk = self.read_word16(k);
                            let mk1 = self.read_word(k1);
                            let a_to_mem = if has_overflow16(self.a) {
                                overflow_correct(self.a)
                            } else {
                                self.a
                            };
                            self.write_word(k, a_to_mem);
                            self.write_word(k1, sign_extend_15_to_16(self.l));
                            self.a = mk;
                            self.l = mk1;
                        }
                        2 => {
                            // TS K (Transfer to Storage with overflow skip)
                            if has_overflow16(self.a) {
                                let corr = overflow_correct(self.a);
                                let s2 = (self.a >> 15) & 1;
                                let max_val = if s2 == 0 { 0o37777 } else { 0o40000 };
                                self.write_word(addr10, sign_extend_15_to_16(max_val));
                                self.a = corr;
                                self.z = (self.z + 1) & 0o7777;
                            } else {
                                self.write_word(addr10, self.a);
                            }
                        }
                        _ => {
                            // XCH K
                            let old_k = self.read_word16(addr10);
                            let a_to_mem = if has_overflow16(self.a) {
                                overflow_correct(self.a)
                            } else {
                                self.a
                            };
                            self.write_word(addr10, a_to_mem);
                            self.a = old_k;
                        }
                    }
                }
                0o6 => {
                    // AD K
                    let v = self.read_word16(addr12);
                    self.a = add16(self.a, v);
                }
                _ => {
                    // MASK K
                    let v = self.read_word(addr12);
                    let res = (self.a & MASK15) & v;
                    self.a = sign_extend_15_to_16(res);
                }
            }
        } else {
            // EXTRACODE instruction
            self.extend = false;
            match op {
                0o0 => {
                    let sub = (insn >> 9) & 0o7;
                    match sub {
                        0 => {
                            // READ KC
                            self.a = sign_extend_15_to_16(self.read_io(io_ch));
                        }
                        1 => {
                            // WRITE KC
                            self.write_io(io_ch, self.a & MASK15);
                        }
                        2 => {
                            // RAND KC
                            let r = (self.a & MASK15) & self.read_io(io_ch);
                            self.a = sign_extend_15_to_16(r);
                        }
                        3 => {
                            // WAND KC
                            let r = (self.a & MASK15) & self.read_io(io_ch);
                            self.write_io(io_ch, r);
                            self.a = sign_extend_15_to_16(r);
                        }
                        4 => {
                            // ROR KC
                            let r = (self.a & MASK15) | self.read_io(io_ch);
                            self.a = sign_extend_15_to_16(r);
                        }
                        5 => {
                            // WOR KC
                            let r = (self.a & MASK15) | self.read_io(io_ch);
                            self.write_io(io_ch, r);
                            self.a = sign_extend_15_to_16(r);
                        }
                        6 => {
                            // RXOR KC
                            let r = (self.a & MASK15) ^ self.read_io(io_ch);
                            self.a = sign_extend_15_to_16(r);
                        }
                        _ => {}
                    }
                }
                0o1 => {
                    if quarter == 0 {
                        // DV K: Double-precision (A, L) / K -> quotient in A, remainder in L
                        let num = dp_to_i32(overflow_correct(self.a) & MASK15, self.l);
                        let den = agc_to_i32_15(self.read_word(addr10));
                        if den != 0 {
                            let quo = num / den;
                            let rem = num % den;
                            self.a = sign_extend_15_to_16(i32_to_agc15(quo));
                            self.l = i32_to_agc15(rem);
                        }
                    } else {
                        // BZF K: Branch Zero to Fixed
                        let a15 = self.a & MASK15;
                        if a15 == PLUS_ZERO || a15 == MINUS_ZERO {
                            self.z = addr12;
                        }
                    }
                }
                0o2 => {
                    match quarter {
                        0 => {
                            // MSU K (Modular Subtract)
                            let a_val = self.a & MASK15;
                            let k_val = self.read_word(addr10);
                            let diff = (a_val as i32) - (k_val as i32);
                            let res = if diff < 0 { (diff + 0o100000) as u16 } else { diff as u16 };
                            self.a = sign_extend_15_to_16(res & MASK15);
                        }
                        1 => {
                            // QXCH K
                            let old_k = self.read_word16(addr10);
                            self.write_word(addr10, self.q);
                            self.q = old_k;
                        }
                        2 => {
                            // AUG K (Augment magnitude away from zero)
                            let v = self.read_word(addr10);
                            let out = if (v & 0o40000) == 0 {
                                add15(v, 1)
                            } else {
                                add15(v, ones_comp15(1))
                            };
                            self.write_word(addr10, sign_extend_15_to_16(out));
                        }
                        _ => {
                            // DIM K (Diminish magnitude toward zero)
                            let v = self.read_word(addr10);
                            if v != PLUS_ZERO && v != MINUS_ZERO {
                                let out = if (v & 0o40000) == 0 {
                                    v - 1
                                } else {
                                    v + 1
                                };
                                self.write_word(addr10, sign_extend_15_to_16(out));
                            }
                        }
                    }
                }
                0o3 => {
                    // DCA K (Double CA)
                    let k = addr12;
                    let k1 = (k + 1) & 0o7777;
                    self.a = self.read_word16(k);
                    self.l = self.read_word(k1);
                }
                0o4 => {
                    // DCS K (Double CS)
                    let k = addr12;
                    let k1 = (k + 1) & 0o7777;
                    self.a = ones_comp16(self.read_word16(k));
                    self.l = ones_comp15(self.read_word(k1));
                }
                0o5 => {
                    // INDEX K (extended)
                    self.index_val = self.read_word(addr12);
                    self.extend = true;
                }
                0o6 => {
                    // SU K
                    let v = self.read_word16(addr12);
                    self.a = add16(self.a, ones_comp16(v));
                }
                _ => {
                    // MP K: 15-bit x 15-bit signed fractional/integer product -> (A, L)
                    let x = agc_to_i32_15(self.a & MASK15);
                    let y = agc_to_i32_15(self.read_word(addr12));
                    let prod = x * y;
                    let (hi, lo) = i32_to_dp(prod);
                    self.a = sign_extend_15_to_16(hi);
                    self.l = lo;
                }
            }
        }
    }
}
