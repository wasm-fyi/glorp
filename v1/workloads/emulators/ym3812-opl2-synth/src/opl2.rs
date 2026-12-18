use crate::tables::{EG_INC, EXP_TABLE, KSL_TABLE, LOG_SIN_TABLE, MULT_TABLE, REG_TO_SLOT};

#[derive(Copy, Clone, PartialEq, Eq)]
pub enum EgState {
    Off = 0,
    Attack = 1,
    Decay = 2,
    Sustain = 3,
    Release = 4,
}

#[derive(Copy, Clone)]
pub struct Slot {
    // 0x20: AM, VIB, EGT, KSR, MULT
    pub am: bool,
    pub vib: bool,
    pub egt: bool,
    pub ksr: bool,
    pub mult: u8,
    // 0x40: KSL, TL
    pub ksl: u8,
    pub tl: u8,
    // 0x60: AR, DR
    pub ar: u8,
    pub dr: u8,
    // 0x80: SL, RR
    pub sl: u8,
    pub rr: u8,
    // 0xE0: Waveform select (0..3 in OPL2)
    pub ws: u8,

    // Phase & envelope runtime state
    pub phase: u32,
    pub eg_state: EgState,
    pub eg_level: u16, // 0 = max volume, 511 = silence (9-bit attenuation)
    pub key_on_mask: u8, // bit 0: normal keyon, bit 1: rhythm keyon
    pub fb_buf: [i32; 2],
}

impl Slot {
    pub const fn new() -> Self {
        Self {
            am: false,
            vib: false,
            egt: false,
            ksr: false,
            mult: 0,
            ksl: 0,
            tl: 63,
            ar: 0,
            dr: 0,
            sl: 0,
            rr: 0,
            ws: 0,
            phase: 0,
            eg_state: EgState::Off,
            eg_level: 511,
            key_on_mask: 0,
            fb_buf: [0, 0],
        }
    }

    pub fn key_on(&mut self, mask: u8) {
        let was_off = self.key_on_mask == 0;
        self.key_on_mask |= mask;
        if was_off {
            self.phase = 0;
            self.eg_state = EgState::Attack;
            if (self.ar << 2) >= 60 {
                self.eg_level = 0;
                self.eg_state = EgState::Decay;
            }
        }
    }

    pub fn key_off(&mut self, mask: u8) {
        let was_on = self.key_on_mask != 0;
        self.key_on_mask &= !mask;
        if was_on && self.key_on_mask == 0 && self.eg_state != EgState::Off {
            self.eg_state = EgState::Release;
        }
    }

    fn effective_rate(&self, base_rate: u8, key_code: u8) -> u8 {
        if base_rate == 0 {
            return 0;
        }
        let rof = if self.ksr { key_code } else { key_code >> 2 };
        let r = (base_rate as u16) * 4 + (rof as u16);
        if r > 63 { 63 } else { r as u8 }
    }

    pub fn advance_eg(&mut self, eg_counter: u32, key_code: u8) {
        let rate = match self.eg_state {
            EgState::Off => return,
            EgState::Attack => self.effective_rate(self.ar, key_code),
            EgState::Decay => self.effective_rate(self.dr, key_code),
            EgState::Sustain => {
                if self.egt {
                    return;
                }
                self.effective_rate(self.rr, key_code)
            }
            EgState::Release => self.effective_rate(self.rr, key_code),
        };
        if rate == 0 {
            return;
        }

        let shift = if rate < 48 { 13 - (rate >> 2) } else { 0 };
        if shift > 0 && (eg_counter & ((1u32 << shift) - 1)) != 0 {
            return;
        }
        let sub_step = ((eg_counter >> shift) & 7) as usize;
        let row = if rate < 48 {
            if rate < 4 { 0 } else { (rate & 3) as usize + 1 }
        } else {
            ((rate - 48) as usize).min(14) + 4
        };
        let row = row.min(18);
        let inc = EG_INC[row][sub_step] as u16;

        match self.eg_state {
            EgState::Attack => {
                if rate >= 60 {
                    self.eg_level = 0;
                    self.eg_state = EgState::Decay;
                } else if inc > 0 {
                    let delta = ((!(self.eg_level as i32)) * (inc as i32)) >> 4;
                    let next = (self.eg_level as i32 + delta).max(0) as u16;
                    self.eg_level = next;
                    if self.eg_level == 0 {
                        self.eg_state = EgState::Decay;
                    }
                }
            }
            EgState::Decay => {
                let sl_level = if self.sl == 15 { 511 } else { (self.sl as u16) << 4 };
                self.eg_level = (self.eg_level + inc).min(511);
                if self.eg_level >= sl_level {
                    self.eg_state = EgState::Sustain;
                }
            }
            EgState::Sustain | EgState::Release => {
                self.eg_level = (self.eg_level + inc).min(511);
                if self.eg_level >= 511 {
                    self.eg_level = 511;
                    self.eg_state = EgState::Off;
                }
            }
            EgState::Off => {}
        }
    }

    pub fn advance_phase(&mut self, fnum: u16, block: u8, vib_val: i32, vib_depth: bool) {
        let mut f = fnum as i32;
        if self.vib {
            let mut dv = ((fnum >> 7) as i32) * vib_val;
            if !vib_depth {
                dv >>= 1;
            }
            f += dv;
        }
        let base_inc = ((f as u32) << (block as u32)) >> 1;
        let inc = (base_inc * MULT_TABLE[self.mult as usize]) >> 1;
        self.phase = self.phase.wrapping_add(inc) & 0xF_FFFF;
    }

    pub fn eval_waveform(&self, phase_mod: i32, ksl_atten: u16, am_atten: u16) -> i32 {
        if self.eg_level >= 511 {
            return 0;
        }
        let p = (((self.phase >> 10) as i32) + phase_mod) & 1023;
        let quadrant = (p >> 8) & 3;
        let idx = (p & 255) as usize;

        let mut neg = false;
        let mut muted = false;
        let lut_idx = match self.ws & 3 {
            0 => {
                // Standard full sine
                neg = quadrant >= 2;
                if (quadrant & 1) == 1 { 255 - idx } else { idx }
            }
            1 => {
                // Half-sine (positive half only)
                if quadrant >= 2 {
                    muted = true;
                    0
                } else if quadrant == 1 {
                    255 - idx
                } else {
                    idx
                }
            }
            2 => {
                // Absolute sine (rectified)
                if (quadrant & 1) == 1 { 255 - idx } else { idx }
            }
            _ => {
                // Quarter-sine pulse (1st and 3rd quadrants only)
                if (quadrant & 1) == 1 {
                    muted = true;
                    0
                } else {
                    idx
                }
            }
        };

        if muted {
            return 0;
        }

        let log_sin = LOG_SIN_TABLE[lut_idx] as u32;
        let total_atten = ((self.eg_level as u32) << 3)
            + ((self.tl as u32) << 5)
            + (ksl_atten as u32)
            + (if self.am { am_atten as u32 } else { 0 });
        let level = log_sin + total_atten;
        if level >= 0x1FFF {
            return 0;
        }
        let shift = (level >> 8) as u32;
        let frac = (level & 0xFF) as usize;
        let mant = (EXP_TABLE[frac] as i32) + 1024;
        let val = (mant << 2) >> shift;
        if neg { -val } else { val }
    }
}

#[derive(Copy, Clone)]
pub struct Channel {
    pub fnum: u16,
    pub block: u8,
    pub key_on: bool,
    pub fb: u8,
    pub cnt: bool, // false = FM (mod -> car), true = Additive (mod + car)
    pub ksl_base: u16,
    pub key_code: u8,
}

impl Channel {
    pub const fn new() -> Self {
        Self {
            fnum: 0,
            block: 0,
            key_on: false,
            fb: 0,
            cnt: false,
            ksl_base: 0,
            key_code: 0,
        }
    }

    pub fn update_key_scale(&mut self, nts: bool) {
        let top4 = ((self.fnum >> 6) & 0x0F) as usize;
        let base = KSL_TABLE[top4] as i32;
        let oct_shift = (7 - (self.block as i32)) * 8;
        let ksl = (base - oct_shift).max(0) as u16;
        self.ksl_base = ksl;
        let fbit = if nts {
            ((self.fnum >> 8) & 1) as u8
        } else {
            ((self.fnum >> 9) & 1) as u8
        };
        self.key_code = (self.block << 1) | fbit;
    }
}

pub struct Ym3812 {
    pub slots: [Slot; 18],
    pub channels: [Channel; 9],
    pub nts: bool,
    pub wse: bool,
    pub am_depth: bool,
    pub vib_depth: bool,
    pub rhythm_mode: bool,
    pub rhythm_bits: u8,
    pub eg_counter: u32,
    pub lfo_am_cnt: u32,
    pub lfo_vib_cnt: u32,
    pub lfsr: u32,
}

impl Ym3812 {
    pub const fn new() -> Self {
        Self {
            slots: [Slot::new(); 18],
            channels: [Channel::new(); 9],
            nts: false,
            wse: false,
            am_depth: false,
            vib_depth: false,
            rhythm_mode: false,
            rhythm_bits: 0,
            eg_counter: 0,
            lfo_am_cnt: 0,
            lfo_vib_cnt: 0,
            lfsr: 0x0000_0001,
        }
    }

    pub fn reset(&mut self) {
        *self = Self::new();
    }

    fn slot_ksl(&self, ch_idx: usize, ksl_mode: u8) -> u16 {
        let base = self.channels[ch_idx].ksl_base;
        match ksl_mode {
            0 => 0,
            1 => base << 1, // 3 dB/oct
            2 => base,      // 1.5 dB/oct
            _ => base << 2, // 6 dB/oct
        }
    }

    pub fn write_reg(&mut self, reg: u8, val: u8) {
        match reg {
            0x01 => {
                self.wse = (val & 0x20) != 0;
            }
            0x08 => {
                self.nts = (val & 0x40) != 0;
                for ch in 0..9 {
                    self.channels[ch].update_key_scale(self.nts);
                }
            }
            0x20..=0x35 => {
                let idx = (reg - 0x20) as usize;
                let s = REG_TO_SLOT[idx];
                if s != 0xFF {
                    let slot = &mut self.slots[s as usize];
                    slot.am = (val & 0x80) != 0;
                    slot.vib = (val & 0x40) != 0;
                    slot.egt = (val & 0x20) != 0;
                    slot.ksr = (val & 0x10) != 0;
                    slot.mult = val & 0x0F;
                }
            }
            0x40..=0x55 => {
                let idx = (reg - 0x40) as usize;
                let s = REG_TO_SLOT[idx];
                if s != 0xFF {
                    let slot = &mut self.slots[s as usize];
                    slot.ksl = (val >> 6) & 3;
                    slot.tl = val & 0x3F;
                }
            }
            0x60..=0x75 => {
                let idx = (reg - 0x60) as usize;
                let s = REG_TO_SLOT[idx];
                if s != 0xFF {
                    let slot = &mut self.slots[s as usize];
                    slot.ar = (val >> 4) & 0x0F;
                    slot.dr = val & 0x0F;
                }
            }
            0x80..=0x95 => {
                let idx = (reg - 0x80) as usize;
                let s = REG_TO_SLOT[idx];
                if s != 0xFF {
                    let slot = &mut self.slots[s as usize];
                    slot.sl = (val >> 4) & 0x0F;
                    slot.rr = val & 0x0F;
                }
            }
            0xA0..=0xA8 => {
                let ch = (reg - 0xA0) as usize;
                self.channels[ch].fnum = (self.channels[ch].fnum & 0x0300) | (val as u16);
                self.channels[ch].update_key_scale(self.nts);
            }
            0xB0..=0xB8 => {
                let ch = (reg - 0xB0) as usize;
                self.channels[ch].fnum =
                    (self.channels[ch].fnum & 0x00FF) | (((val as u16) & 3) << 8);
                self.channels[ch].block = (val >> 2) & 7;
                let new_key = (val & 0x20) != 0;
                self.channels[ch].update_key_scale(self.nts);
                if new_key != self.channels[ch].key_on {
                    self.channels[ch].key_on = new_key;
                    let m = ch * 2;
                    let c = m + 1;
                    if new_key {
                        self.slots[m].key_on(1);
                        self.slots[c].key_on(1);
                    } else {
                        self.slots[m].key_off(1);
                        self.slots[c].key_off(1);
                    }
                }
            }
            0xBD => {
                self.am_depth = (val & 0x80) != 0;
                self.vib_depth = (val & 0x40) != 0;
                let new_rhythm = (val & 0x20) != 0;
                let bits = val & 0x1F;
                if new_rhythm != self.rhythm_mode && !new_rhythm {
                    // Turn off rhythm key-on bits when leaving rhythm mode
                    for s in 12..18 {
                        self.slots[s].key_off(2);
                    }
                }
                self.rhythm_mode = new_rhythm;
                self.rhythm_bits = bits;
                if self.rhythm_mode {
                    // BD: ch6 slots 12 & 13
                    if (bits & 0x10) != 0 {
                        self.slots[12].key_on(2);
                        self.slots[13].key_on(2);
                    } else {
                        self.slots[12].key_off(2);
                        self.slots[13].key_off(2);
                    }
                    // HH: ch7 mod (slot 14)
                    if (bits & 0x01) != 0 { self.slots[14].key_on(2); } else { self.slots[14].key_off(2); }
                    // SD: ch7 car (slot 15)
                    if (bits & 0x08) != 0 { self.slots[15].key_on(2); } else { self.slots[15].key_off(2); }
                    // TOM: ch8 mod (slot 16)
                    if (bits & 0x04) != 0 { self.slots[16].key_on(2); } else { self.slots[16].key_off(2); }
                    // CYM: ch8 car (slot 17)
                    if (bits & 0x02) != 0 { self.slots[17].key_on(2); } else { self.slots[17].key_off(2); }
                }
            }
            0xC0..=0xC8 => {
                let ch = (reg - 0xC0) as usize;
                self.channels[ch].fb = (val >> 1) & 7;
                self.channels[ch].cnt = (val & 1) != 0;
            }
            0xE0..=0xF5 => {
                if self.wse {
                    let idx = (reg - 0xE0) as usize;
                    let s = REG_TO_SLOT[idx];
                    if s != 0xFF {
                        self.slots[s as usize].ws = val & 3;
                    }
                }
            }
            _ => {}
        }
    }

    fn advance_lfsr(&mut self) -> u32 {
        let bit = ((self.lfsr >> 22) ^ (self.lfsr >> 15) ^ (self.lfsr >> 14) ^ self.lfsr) & 1;
        self.lfsr = ((self.lfsr << 1) | bit) & 0x7F_FFFF;
        if self.lfsr == 0 {
            self.lfsr = 1;
        }
        bit
    }

    pub fn step_sample(&mut self) -> i16 {
        self.eg_counter = self.eg_counter.wrapping_add(1);
        self.lfo_am_cnt = self.lfo_am_cnt.wrapping_add(1);
        self.lfo_vib_cnt = self.lfo_vib_cnt.wrapping_add(1);

        // Triangle LFO for AM (tremolo)
        let am_step = ((self.lfo_am_cnt >> 6) & 0x3F) as u16;
        let mut am_atten = if am_step < 32 { am_step << 2 } else { (63 - am_step) << 2 };
        if !self.am_depth {
            am_atten >>= 2;
        }

        // 8-step vibrato LFO
        let vib_phase = (self.lfo_vib_cnt >> 10) & 7;
        let vib_val = match vib_phase {
            1 | 3 => 1,
            2 => 2,
            5 | 7 => -1,
            6 => -2,
            _ => 0,
        };

        let noise_bit = self.advance_lfsr();

        // Advance phase & envelope for all 18 slots
        for ch in 0..9 {
            let fnum = self.channels[ch].fnum;
            let block = self.channels[ch].block;
            let key_code = self.channels[ch].key_code;
            for s in 0..2 {
                let idx = ch * 2 + s;
                self.slots[idx].advance_phase(fnum, block, vib_val, self.vib_depth);
                self.slots[idx].advance_eg(self.eg_counter, key_code);
            }
        }

        let mut mix: i32 = 0;
        let fm_channels = if self.rhythm_mode { 6 } else { 9 };

        for ch in 0..fm_channels {
            let m = ch * 2;
            let c = m + 1;
            let fb = self.channels[ch].fb;
            let cnt = self.channels[ch].cnt;

            let fb_mod = if fb == 0 {
                0
            } else {
                (self.slots[m].fb_buf[0] + self.slots[m].fb_buf[1]) >> (9 - fb)
            };

            let ksl_m = self.slot_ksl(ch, self.slots[m].ksl);
            let ksl_c = self.slot_ksl(ch, self.slots[c].ksl);

            let mod_out = self.slots[m].eval_waveform(fb_mod, ksl_m, am_atten);
            self.slots[m].fb_buf[1] = self.slots[m].fb_buf[0];
            self.slots[m].fb_buf[0] = mod_out;

            let ch_out = if cnt {
                // Additive mode: mod + car
                let car_out = self.slots[c].eval_waveform(0, ksl_c, am_atten);
                mod_out + car_out
            } else {
                // FM mode: mod modulates car phase
                self.slots[c].eval_waveform(mod_out >> 1, ksl_c, am_atten)
            };
            mix += ch_out;
        }

        if self.rhythm_mode {
            // Bass Drum (Ch6, slots 12 & 13)
            let fb6 = self.channels[6].fb;
            let fb_mod = if fb6 == 0 {
                0
            } else {
                (self.slots[12].fb_buf[0] + self.slots[12].fb_buf[1]) >> (9 - fb6)
            };
            let ksl12 = self.slot_ksl(6, self.slots[12].ksl);
            let ksl13 = self.slot_ksl(6, self.slots[13].ksl);
            let mod6 = self.slots[12].eval_waveform(fb_mod, ksl12, am_atten);
            self.slots[12].fb_buf[1] = self.slots[12].fb_buf[0];
            self.slots[12].fb_buf[0] = mod6;
            let bd = if self.channels[6].cnt {
                self.slots[13].eval_waveform(0, ksl13, am_atten)
            } else {
                self.slots[13].eval_waveform(mod6 >> 1, ksl13, am_atten)
            };
            mix += bd * 2;

            // Phase interaction for HH (slot 14) and CYM (slot 17)
            let p7m = self.slots[14].phase >> 10;
            let p8c = self.slots[17].phase >> 10;
            let hh_bit = ((((p7m >> 2) ^ (p7m >> 7)) | (p7m >> 3)) ^ ((p8c >> 5) ^ (p8c >> 3))) & 1;

            // High-Hat (slot 14)
            let hh_phase = if hh_bit != 0 {
                if noise_bit != 0 { 0xD0 } else { 0x34 }
            } else {
                if noise_bit != 0 { 0x2D0 } else { 0x234 }
            };
            let ksl14 = self.slot_ksl(7, self.slots[14].ksl);
            let hh = self.slots[14].eval_waveform(hh_phase as i32, ksl14, am_atten);

            // Snare Drum (slot 15)
            let sd_phase = if ((p7m >> 8) & 1) != 0 {
                if noise_bit != 0 { 0x300 } else { 0x200 }
            } else {
                if noise_bit != 0 { 0x100 } else { 0x000 }
            };
            let ksl15 = self.slot_ksl(7, self.slots[15].ksl);
            let sd = self.slots[15].eval_waveform(sd_phase, ksl15, am_atten);

            // Tom-Tom (slot 16)
            let ksl16 = self.slot_ksl(8, self.slots[16].ksl);
            let tom = self.slots[16].eval_waveform(0, ksl16, am_atten);

            // Top Cymbal (slot 17)
            let cym_phase = if hh_bit != 0 { 0x300 } else { 0x100 };
            let ksl17 = self.slot_ksl(8, self.slots[17].ksl);
            let cym = self.slots[17].eval_waveform(cym_phase, ksl17, am_atten);

            mix += (hh + sd + tom + cym) * 2;
        }

        mix.clamp(-32768, 32767) as i16
    }
}
