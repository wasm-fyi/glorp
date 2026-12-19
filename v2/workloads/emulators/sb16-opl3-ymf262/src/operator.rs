use crate::tables::{eval_opl3_waveform, KSL_TABLE, MULT_TABLE};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnvStage {
    Off = 0,
    Attack = 1,
    Decay = 2,
    Sustain = 3,
    Release = 4,
}

#[derive(Clone, Copy)]
pub struct Operator {
    // Registers
    pub am: bool,
    pub vib: bool,
    pub egt: bool, // sustain type (1 = sustained until key-off, 0 = percussive)
    pub ksr: bool,
    pub mult: u8,
    pub ksl: u8,
    pub tl: u8,    // total level (0..63)
    pub ar: u8,    // attack rate (0..15)
    pub dr: u8,    // decay rate (0..15)
    pub sl: u8,    // sustain level (0..15)
    pub rr: u8,    // release rate (0..15)
    pub ws: u8,    // waveform select (0..7)

    // Runtime state
    pub phase: u32,      // 20-bit phase accumulator (upper 10 bits = table index)
    pub env_level: i32,  // 9-bit attenuation (0 = max volume, 511 = silent)
    pub stage: EnvStage,
    pub key_on: bool,
    pub prev_out: [i32; 2],
    pub last_out: i32,
}

impl Operator {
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
            env_level: 511,
            stage: EnvStage::Off,
            key_on: false,
            prev_out: [0, 0],
            last_out: 0,
        }
    }

    pub fn reset(&mut self) {
        *self = Self::new();
    }

    pub fn set_key(&mut self, on: bool) {
        if on && !self.key_on {
            self.key_on = true;
            self.phase = 0;
            if self.ar == 15 {
                self.env_level = 0;
                self.stage = EnvStage::Decay;
            } else {
                self.stage = EnvStage::Attack;
            }
        } else if !on && self.key_on {
            self.key_on = false;
            if self.stage != EnvStage::Off {
                self.stage = EnvStage::Release;
            }
        }
    }

    #[inline]
    pub fn effective_rate(&self, base_rate: u8, key_code: u32) -> u32 {
        if base_rate == 0 {
            return 0;
        }
        let ksr_val = if self.ksr { key_code } else { key_code >> 2 };
        ((base_rate as u32) * 4 + ksr_val).min(63)
    }

    /// Advance ADSR envelope generator on each sample tick (scaled by global sample counter).
    pub fn tick_env(&mut self, tick: u32, key_code: u32) {
        match self.stage {
            EnvStage::Off => {
                self.env_level = 511;
            }
            EnvStage::Attack => {
                let rate = self.effective_rate(self.ar, key_code);
                if rate >= 60 {
                    self.env_level = 0;
                    self.stage = EnvStage::Decay;
                } else if rate > 0 {
                    let shift = 13u32.saturating_sub(rate >> 2);
                    if (tick & ((1u32 << shift) - 1)) == 0 {
                        let step = (self.env_level >> 3) + 1;
                        self.env_level = (self.env_level - step).max(0);
                        if self.env_level <= 0 {
                            self.env_level = 0;
                            self.stage = EnvStage::Decay;
                        }
                    }
                }
            }
            EnvStage::Decay => {
                let sustain_lvl = if self.sl == 15 { 496 } else { (self.sl as i32) << 4 };
                if self.env_level >= sustain_lvl {
                    self.stage = EnvStage::Sustain;
                } else {
                    let rate = self.effective_rate(self.dr, key_code);
                    if rate > 0 {
                        let shift = 13u32.saturating_sub(rate >> 2);
                        if (tick & ((1u32 << shift) - 1)) == 0 {
                            self.env_level = (self.env_level + 1 + ((rate & 3) as i32)).min(511);
                        }
                    }
                }
            }
            EnvStage::Sustain => {
                if !self.egt {
                    // Percussive envelope decays during sustain at release rate
                    let rate = self.effective_rate(self.rr, key_code);
                    if rate > 0 {
                        let shift = 13u32.saturating_sub(rate >> 2);
                        if (tick & ((1u32 << shift) - 1)) == 0 {
                            self.env_level = (self.env_level + 1).min(511);
                            if self.env_level >= 511 {
                                self.stage = EnvStage::Off;
                            }
                        }
                    }
                }
            }
            EnvStage::Release => {
                let rate = self.effective_rate(self.rr, key_code);
                if rate >= 60 {
                    self.env_level = 511;
                    self.stage = EnvStage::Off;
                } else if rate > 0 {
                    let shift = 13u32.saturating_sub(rate >> 2);
                    if (tick & ((1u32 << shift) - 1)) == 0 {
                        self.env_level = (self.env_level + 2 + ((rate & 3) as i32)).min(511);
                        if self.env_level >= 511 {
                            self.env_level = 511;
                            self.stage = EnvStage::Off;
                        }
                    }
                }
            }
        }
    }

    /// Compute one sample for this operator given channel frequency/block, KSL, tremolo, and phase modulation.
    pub fn sample(
        &mut self,
        f_num: u32,
        block: u32,
        vibrato_delta: i32,
        tremolo_atten: i32,
        modulation: i32,
    ) -> i32 {
        let eff_f = if self.vib {
            (f_num as i32 + vibrato_delta).max(0) as u32
        } else {
            f_num
        };
        let inc = (((eff_f << block) >> 1) * MULT_TABLE[(self.mult & 15) as usize]) >> 1;
        self.phase = (self.phase + inc) & 0xF_FFFF;

        if self.stage == EnvStage::Off {
            self.last_out = 0;
            return 0;
        }

        let ksl_base = (KSL_TABLE[(f_num >> 6) as usize] as i32) - (((7 - block as i32) * 8).max(0));
        let ksl_atten = if self.ksl == 0 || ksl_base <= 0 {
            0
        } else {
            ksl_base >> (3 - self.ksl)
        };
        let am_atten = if self.am { tremolo_atten } else { 0 };
        let total_env = (self.env_level + ((self.tl as i32) << 2) + ksl_atten + am_atten) << 3;

        let phase10 = ((self.phase >> 10) as i32 + (modulation >> 1)) as u32;
        let out = eval_opl3_waveform(self.ws, phase10, total_env);
        self.prev_out[1] = self.prev_out[0];
        self.prev_out[0] = out;
        self.last_out = out;
        out
    }

    #[inline]
    pub fn feedback_mod(&self, fb: u8) -> i32 {
        if fb == 0 {
            0
        } else {
            (self.prev_out[0] + self.prev_out[1]) >> (9 - fb)
        }
    }
}
