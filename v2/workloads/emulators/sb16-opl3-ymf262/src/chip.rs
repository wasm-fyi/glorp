use crate::operator::Operator;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

// Mapping from register slot offset (0..21 within a bank) to operator index (0..17 within bank)
const SLOT_TO_OP: [i8; 22] = [
    0, 1, 2, 3, 4, 5, -1, -1,
    6, 7, 8, 9, 10, 11, -1, -1,
    12, 13, 14, 15, 16, 17,
];

// Channel (0..8) -> (mod_op, car_op) within a bank
const CH_TO_OPS: [(usize, usize); 9] = [
    (0, 3),
    (1, 4),
    (2, 5),
    (6, 9),
    (7, 10),
    (8, 11),
    (12, 15),
    (13, 16),
    (14, 17),
];

// 6 4-operator channel pairs across the 18 channels:
// Pair 0..2 in bank 0: (ch 0, ch 3), (ch 1, ch 4), (ch 2, ch 5)
// Pair 3..5 in bank 1: (ch 9, ch 12), (ch 10, ch 13), (ch 11, ch 14)
const FOUR_OP_PAIRS: [(usize, usize); 6] = [
    (0, 3),
    (1, 4),
    (2, 5),
    (9, 12),
    (10, 13),
    (11, 14),
];

#[derive(Clone, Copy)]
pub struct Channel {
    pub f_num: u16,
    pub block: u8,
    pub key_on: bool,
    pub fb: u8,
    pub cnt: bool,    // 0 = FM, 1 = additive
    pub pan_mask: u8, // bits 4..7 = CHA, CHB, CHC, CHD (4-channel OPL3 routing)
}

impl Channel {
    pub const fn new() -> Self {
        Self {
            f_num: 0,
            block: 0,
            key_on: false,
            fb: 0,
            cnt: false,
            pan_mask: 0x3, // CHA + CHB enabled by default
        }
    }
}

pub struct Opl3Chip {
    pub ops: [Operator; 36],
    pub chs: [Channel; 18],
    pub opl3_mode: bool,
    pub four_op_mask: u8, // 6 bits controlling FOUR_OP_PAIRS
    pub nts: bool,
    pub lfo_tick: u32,
}

impl Opl3Chip {
    pub const fn new() -> Self {
        Self {
            ops: [Operator::new(); 36],
            chs: [Channel::new(); 18],
            opl3_mode: false,
            four_op_mask: 0,
            nts: false,
            lfo_tick: 0,
        }
    }

    pub fn reset(&mut self) {
        for op in self.ops.iter_mut() {
            op.reset();
        }
        for ch in self.chs.iter_mut() {
            *ch = Channel::new();
        }
        self.opl3_mode = false;
        self.four_op_mask = 0;
        self.nts = false;
        self.lfo_tick = 0;
    }

    fn channel_ops(ch: usize) -> (usize, usize) {
        let bank = ch / 9;
        let local = ch % 9;
        let (m, c) = CH_TO_OPS[local];
        (bank * 18 + m, bank * 18 + c)
    }

    pub fn write_reg(&mut self, reg: u16, val: u8) {
        let bank = if (reg & 0x100) != 0 { 1usize } else { 0usize };
        let r = (reg & 0xFF) as u8;

        if bank == 1 && r == 0x04 {
            self.four_op_mask = val & 0x3F;
            return;
        }
        if bank == 1 && r == 0x05 {
            self.opl3_mode = (val & 1) != 0;
            return;
        }
        if bank == 0 && r == 0x08 {
            self.nts = (val & 0x40) != 0;
            return;
        }

        // Operator registers: 0x20..0x35, 0x40..0x55, 0x60..0x75, 0x80..0x95, 0xE0..0xF5
        let slot_off = (r & 0x1F) as usize;
        if slot_off < 22 && SLOT_TO_OP[slot_off] >= 0 {
            let op_idx = bank * 18 + (SLOT_TO_OP[slot_off] as usize);
            match r & 0xE0 {
                0x20 => {
                    let op = &mut self.ops[op_idx];
                    op.am = (val & 0x80) != 0;
                    op.vib = (val & 0x40) != 0;
                    op.egt = (val & 0x20) != 0;
                    op.ksr = (val & 0x10) != 0;
                    op.mult = val & 0x0F;
                    return;
                }
                0x40 => {
                    let op = &mut self.ops[op_idx];
                    op.ksl = (val >> 6) & 3;
                    op.tl = val & 0x3F;
                    return;
                }
                0x60 => {
                    let op = &mut self.ops[op_idx];
                    op.ar = (val >> 4) & 0x0F;
                    op.dr = val & 0x0F;
                    return;
                }
                0x80 => {
                    let op = &mut self.ops[op_idx];
                    op.sl = (val >> 4) & 0x0F;
                    op.rr = val & 0x0F;
                    return;
                }
                0xE0 => {
                    let op = &mut self.ops[op_idx];
                    op.ws = if self.opl3_mode { val & 7 } else { val & 3 };
                    return;
                }
                _ => {}
            }
        }

        // Channel registers: 0xA0..0xA8, 0xB0..0xB8, 0xC0..0xC8
        let ch_local = (r & 0x0F) as usize;
        if ch_local < 9 {
            let ch_idx = bank * 9 + ch_local;
            match r & 0xF0 {
                0xA0 => {
                    let ch = &mut self.chs[ch_idx];
                    ch.f_num = (ch.f_num & 0x300) | (val as u16);
                }
                0xB0 => {
                    let old_key = self.chs[ch_idx].key_on;
                    let new_key = (val & 0x20) != 0;
                    {
                        let ch = &mut self.chs[ch_idx];
                        ch.f_num = (ch.f_num & 0xFF) | (((val & 3) as u16) << 8);
                        ch.block = (val >> 2) & 7;
                        ch.key_on = new_key;
                    }
                    if new_key != old_key {
                        // If this channel is the primary of an active 4-op pair, trigger all 4 operators
                        let mut handled_4op = false;
                        if self.opl3_mode {
                            for (p, &(c0, c1)) in FOUR_OP_PAIRS.iter().enumerate() {
                                if ((self.four_op_mask >> p) & 1) != 0 && ch_idx == c0 {
                                    let (m0, k0) = Self::channel_ops(c0);
                                    let (m1, k1) = Self::channel_ops(c1);
                                    self.ops[m0].set_key(new_key);
                                    self.ops[k0].set_key(new_key);
                                    self.ops[m1].set_key(new_key);
                                    self.ops[k1].set_key(new_key);
                                    handled_4op = true;
                                    break;
                                }
                            }
                        }
                        if !handled_4op {
                            let (m, c) = Self::channel_ops(ch_idx);
                            self.ops[m].set_key(new_key);
                            self.ops[c].set_key(new_key);
                        }
                    }
                }
                0xC0 => {
                    let ch = &mut self.chs[ch_idx];
                    ch.cnt = (val & 1) != 0;
                    ch.fb = (val >> 1) & 7;
                    ch.pan_mask = if self.opl3_mode {
                        (val >> 4) & 0x0F
                    } else {
                        0x03
                    };
                }
                _ => {}
            }
        }
    }

    #[inline]
    fn route_4ch(out: i32, pan_mask: u8) -> [i32; 4] {
        [
            if (pan_mask & 1) != 0 { out } else { 0 },
            if (pan_mask & 2) != 0 { out } else { 0 },
            if (pan_mask & 4) != 0 { out } else { 0 },
            if (pan_mask & 8) != 0 { out } else { 0 },
        ]
    }

    /// Generate one 4-channel stereo frame `[CHA, CHB, CHC, CHD]` across all 18 channels (2-op and 4-op).
    pub fn step_frame(&mut self) -> [i32; 4] {
        self.lfo_tick = self.lfo_tick.wrapping_add(1);
        let tick = self.lfo_tick;
        let vib_phase = ((tick >> 10) & 7) as i32;
        let vib_delta = match vib_phase {
            1 | 3 => 1,
            2 => 2,
            5 | 7 => -1,
            6 => -2,
            _ => 0,
        };
        let trem_phase = ((tick >> 8) & 31) as i32;
        let trem_atten = if trem_phase < 16 { trem_phase } else { 31 - trem_phase };

        let mut is_sec_4op = [false; 18];
        let mut is_pri_4op = [false; 18];
        if self.opl3_mode {
            for (p, &(c0, c1)) in FOUR_OP_PAIRS.iter().enumerate() {
                if ((self.four_op_mask >> p) & 1) != 0 {
                    is_pri_4op[c0] = true;
                    is_sec_4op[c1] = true;
                }
            }
        }

        #[cfg(target_arch = "wasm32")]
        let mut acc_v = i32x4_splat(0);
        #[cfg(not(target_arch = "wasm32"))]
        let mut acc = [0i32; 4];

        for ch_idx in 0..18usize {
            if is_sec_4op[ch_idx] {
                continue;
            }
            let f_num = self.chs[ch_idx].f_num as u32;
            let block = self.chs[ch_idx].block as u32;
            let key_code = (block << 1) | ((f_num >> if self.nts { 8 } else { 9 }) & 1);

            let ch_out: i32;
            let pan: u8;

            if is_pri_4op[ch_idx] {
                let sec_idx = ch_idx + 3;
                let (m0, k0) = Self::channel_ops(ch_idx);
                let (m1, k1) = Self::channel_ops(sec_idx);
                let fb = self.chs[ch_idx].fb;
                let mode4 = ((self.chs[ch_idx].cnt as u8) << 1) | (self.chs[sec_idx].cnt as u8);
                pan = self.chs[ch_idx].pan_mask;

                self.ops[m0].tick_env(tick, key_code);
                self.ops[k0].tick_env(tick, key_code);
                self.ops[m1].tick_env(tick, key_code);
                self.ops[k1].tick_env(tick, key_code);

                let fb_mod = self.ops[m0].feedback_mod(fb);
                let s0 = self.ops[m0].sample(f_num, block, vib_delta, trem_atten, fb_mod);
                ch_out = match mode4 {
                    0 => {
                        // FM-FM: op0 -> op1 -> op2 -> op3
                        let s1 = self.ops[k0].sample(f_num, block, vib_delta, trem_atten, s0);
                        let s2 = self.ops[m1].sample(f_num, block, vib_delta, trem_atten, s1);
                        self.ops[k1].sample(f_num, block, vib_delta, trem_atten, s2)
                    }
                    1 => {
                        // AM-FM: op0 + (op1 -> op2 -> op3)
                        let s1 = self.ops[k0].sample(f_num, block, vib_delta, trem_atten, 0);
                        let s2 = self.ops[m1].sample(f_num, block, vib_delta, trem_atten, s1);
                        s0 + self.ops[k1].sample(f_num, block, vib_delta, trem_atten, s2)
                    }
                    2 => {
                        // FM-AM: (op0 -> op1) + (op2 -> op3)
                        let s1 = self.ops[k0].sample(f_num, block, vib_delta, trem_atten, s0);
                        let s2 = self.ops[m1].sample(f_num, block, vib_delta, trem_atten, 0);
                        s1 + self.ops[k1].sample(f_num, block, vib_delta, trem_atten, s2)
                    }
                    _ => {
                        // AM-AM: op0 + (op1 -> op2) + op3
                        let s1 = self.ops[k0].sample(f_num, block, vib_delta, trem_atten, 0);
                        let s2 = self.ops[m1].sample(f_num, block, vib_delta, trem_atten, s1);
                        let s3 = self.ops[k1].sample(f_num, block, vib_delta, trem_atten, 0);
                        s0 + s2 + s3
                    }
                };
            } else {
                let (m, c) = Self::channel_ops(ch_idx);
                let fb = self.chs[ch_idx].fb;
                let cnt = self.chs[ch_idx].cnt;
                pan = self.chs[ch_idx].pan_mask;

                self.ops[m].tick_env(tick, key_code);
                self.ops[c].tick_env(tick, key_code);

                let fb_mod = self.ops[m].feedback_mod(fb);
                let s0 = self.ops[m].sample(f_num, block, vib_delta, trem_atten, fb_mod);
                if cnt {
                    let s1 = self.ops[c].sample(f_num, block, vib_delta, trem_atten, 0);
                    ch_out = s0 + s1;
                } else {
                    ch_out = self.ops[c].sample(f_num, block, vib_delta, trem_atten, s0);
                }
            }

            let routed = Self::route_4ch(ch_out, pan);
            #[cfg(target_arch = "wasm32")]
            {
                let v = i32x4(routed[0], routed[1], routed[2], routed[3]);
                acc_v = i32x4_add(acc_v, v);
            }
            #[cfg(not(target_arch = "wasm32"))]
            for i in 0..4 {
                acc[i] += routed[i];
            }
        }

        #[cfg(target_arch = "wasm32")]
        {
            let clamped = i32x4_min(
                i32x4_max(acc_v, i32x4_splat(-32768)),
                i32x4_splat(32767),
            );
            [
                i32x4_extract_lane::<0>(clamped),
                i32x4_extract_lane::<1>(clamped),
                i32x4_extract_lane::<2>(clamped),
                i32x4_extract_lane::<3>(clamped),
            ]
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            [
                acc[0].clamp(-32768, 32767),
                acc[1].clamp(-32768, 32767),
                acc[2].clamp(-32768, 32767),
                acc[3].clamp(-32768, 32767),
            ]
        }
    }
}
