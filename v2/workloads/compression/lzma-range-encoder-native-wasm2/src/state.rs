pub const NUM_STATES: usize = 12;
pub const NUM_POS_STATES_MAX: usize = 16; // 1 << 4
pub const NUM_LEN_TO_POS_STATES: usize = 4;
pub const NUM_POS_SLOTS: usize = 64;
pub const NUM_ALIGN_BITS: usize = 4;
pub const ALIGN_TABLE_SIZE: usize = 1 << NUM_ALIGN_BITS;
pub const START_POS_MODEL_INDEX: usize = 4;
pub const END_POS_MODEL_INDEX: usize = 14;
pub const NUM_FULL_DISTANCES: usize = 1 << (END_POS_MODEL_INDEX / 2); // 128

pub const MATCH_MIN_LEN: usize = 2;
pub const MATCH_MAX_LEN: usize = 273;

pub const PROB_BITS: u32 = 11;
pub const PROB_INIT: u16 = 1 << (PROB_BITS - 1); // 1024
pub const MOVE_BITS: u32 = 5;

pub const MAX_LC_LP: usize = 4;
pub const MAX_LIT_STATES: usize = 1 << MAX_LC_LP; // 16
pub const LIT_CODER_SIZE: usize = 0x300;
pub const MAX_LIT_PROBS: usize = MAX_LIT_STATES * LIT_CODER_SIZE; // 12288

pub const DICT_SIZE: usize = 32768;
pub const MAX_INPUT: usize = 24576;
pub const MAX_COMP: usize = 36864;

#[derive(Clone, Copy)]
pub struct LzmaProps {
    pub lc: u8,
    pub lp: u8,
    pub pb: u8,
}

impl LzmaProps {
    #[inline]
    pub const fn new(lc: u8, lp: u8, pb: u8) -> Self {
        Self { lc, lp, pb }
    }

    #[inline]
    pub fn to_byte(self) -> u8 {
        (self.pb * 5 + self.lp) * 9 + self.lc
    }

    #[inline]
    pub fn from_byte(mut b: u8) -> Option<Self> {
        if b >= 9 * 5 * 5 {
            return None;
        }
        let lc = b % 9;
        b /= 9;
        let lp = b % 5;
        let pb = b / 5;
        if (lc + lp) as usize > MAX_LC_LP || pb > 4 {
            return None;
        }
        Some(Self { lc, lp, pb })
    }

    #[inline]
    pub fn num_lit_states(self) -> usize {
        1usize << ((self.lc + self.lp) as usize)
    }

    #[inline]
    pub fn pos_mask(self) -> usize {
        (1usize << (self.pb as usize)) - 1
    }

    #[inline]
    pub fn lp_mask(self) -> usize {
        (1usize << (self.lp as usize)) - 1
    }
}

/// 12-state LZMA context finite-state machine
#[derive(Clone, Copy)]
pub struct State(pub usize);

impl State {
    #[inline]
    pub const fn new() -> Self {
        Self(0)
    }

    #[inline]
    pub fn is_char(self) -> bool {
        self.0 < 7
    }

    #[inline]
    pub fn update_char(&mut self) {
        self.0 = if self.0 < 4 {
            0
        } else if self.0 < 10 {
            self.0 - 3
        } else {
            self.0 - 6
        };
    }

    #[inline]
    pub fn update_match(&mut self) {
        self.0 = if self.0 < 7 { 7 } else { 10 };
    }

    #[inline]
    pub fn update_rep(&mut self) {
        self.0 = if self.0 < 7 { 8 } else { 11 };
    }

    #[inline]
    pub fn update_short_rep(&mut self) {
        self.0 = if self.0 < 7 { 9 } else { 11 };
    }
}

#[inline]
pub fn len_to_pos_state(len: usize) -> usize {
    let s = len - MATCH_MIN_LEN;
    if s < NUM_LEN_TO_POS_STATES {
        s
    } else {
        NUM_LEN_TO_POS_STATES - 1
    }
}

#[inline]
pub fn get_pos_slot(dist: u32) -> usize {
    if dist < 4 {
        return dist as usize;
    }
    let msb = 31 - dist.leading_zeros();
    ((msb << 1) + ((dist >> (msb - 1)) & 1)) as usize
}
