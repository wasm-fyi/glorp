use crate::range::{
    get_bit_price, get_bit_price0, get_bit_price1, RangeDecoder, RangeEncoder, BIT_PRICE_SHIFT_BITS,
};
use crate::state::{
    get_pos_slot, len_to_pos_state, LzmaProps, ALIGN_TABLE_SIZE, END_POS_MODEL_INDEX,
    LIT_CODER_SIZE, MATCH_MIN_LEN, MAX_LIT_PROBS, NUM_ALIGN_BITS, NUM_FULL_DISTANCES,
    NUM_LEN_TO_POS_STATES, NUM_POS_SLOTS, NUM_POS_STATES_MAX, NUM_STATES, PROB_INIT,
    START_POS_MODEL_INDEX,
};

pub struct LenModel {
    pub choice: u16,
    pub choice2: u16,
    pub low: [[u16; 8]; NUM_POS_STATES_MAX],
    pub mid: [[u16; 8]; NUM_POS_STATES_MAX],
    pub high: [u16; 256],
}

impl LenModel {
    pub const fn new() -> Self {
        Self {
            choice: 0,
            choice2: 0,
            low: [[0; 8]; NUM_POS_STATES_MAX],
            mid: [[0; 8]; NUM_POS_STATES_MAX],
            high: [0; 256],
        }
    }

    pub fn reset(&mut self) {
        self.choice = PROB_INIT;
        self.choice2 = PROB_INIT;
        let mut i = 0usize;
        while i < NUM_POS_STATES_MAX {
            let mut j = 0usize;
            while j < 8 {
                self.low[i][j] = PROB_INIT;
                self.mid[i][j] = PROB_INIT;
                j += 1;
            }
            i += 1;
        }
        let mut k = 0usize;
        while k < 256 {
            self.high[k] = PROB_INIT;
            k += 1;
        }
    }

    pub fn encode(&mut self, rc: &mut RangeEncoder, len: usize, pos_state: usize) {
        let sym = (len - MATCH_MIN_LEN) as u32;
        if sym < 8 {
            rc.encode_bit(&mut self.choice, 0);
            rc.encode_bit_tree(&mut self.low[pos_state], 3, sym);
        } else {
            rc.encode_bit(&mut self.choice, 1);
            if sym < 16 {
                rc.encode_bit(&mut self.choice2, 0);
                rc.encode_bit_tree(&mut self.mid[pos_state], 3, sym - 8);
            } else {
                rc.encode_bit(&mut self.choice2, 1);
                rc.encode_bit_tree(&mut self.high, 8, sym - 16);
            }
        }
    }

    pub fn decode(&mut self, rc: &mut RangeDecoder, pos_state: usize) -> usize {
        if rc.decode_bit(&mut self.choice) == 0 {
            MATCH_MIN_LEN + rc.decode_bit_tree(&mut self.low[pos_state], 3) as usize
        } else if rc.decode_bit(&mut self.choice2) == 0 {
            MATCH_MIN_LEN + 8 + rc.decode_bit_tree(&mut self.mid[pos_state], 3) as usize
        } else {
            MATCH_MIN_LEN + 16 + rc.decode_bit_tree(&mut self.high, 8) as usize
        }
    }

    pub fn price(&self, len: usize, pos_state: usize) -> u32 {
        let sym = (len - MATCH_MIN_LEN) as u32;
        if sym < 8 {
            get_bit_price0(self.choice) + bit_tree_price(&self.low[pos_state], 3, sym)
        } else if sym < 16 {
            get_bit_price1(self.choice)
                + get_bit_price0(self.choice2)
                + bit_tree_price(&self.mid[pos_state], 3, sym - 8)
        } else {
            get_bit_price1(self.choice)
                + get_bit_price1(self.choice2)
                + bit_tree_price(&self.high, 8, sym - 16)
        }
    }
}

#[inline]
pub fn bit_tree_price(probs: &[u16], num_bits: u32, symbol: u32) -> u32 {
    let mut price = 0u32;
    let mut m = 1usize;
    let mut i = num_bits;
    while i > 0 {
        i -= 1;
        let bit = (symbol >> i) & 1;
        price += get_bit_price(probs[m], bit);
        m = (m << 1) | (bit as usize);
    }
    price
}

#[inline]
pub fn bit_tree_reverse_price(probs: &[u16], offset: usize, num_bits: u32, mut symbol: u32) -> u32 {
    let mut price = 0u32;
    let mut m = 1usize;
    let mut i = 0u32;
    while i < num_bits {
        let bit = symbol & 1;
        price += get_bit_price(probs[offset + m], bit);
        m = (m << 1) | (bit as usize);
        symbol >>= 1;
        i += 1;
    }
    price
}

pub struct LzmaModels {
    pub is_match: [[u16; NUM_POS_STATES_MAX]; NUM_STATES],
    pub is_rep: [u16; NUM_STATES],
    pub is_rep_g0: [u16; NUM_STATES],
    pub is_rep_g1: [u16; NUM_STATES],
    pub is_rep_g2: [u16; NUM_STATES],
    pub is_rep0_long: [[u16; NUM_POS_STATES_MAX]; NUM_STATES],
    pub pos_slot: [[u16; NUM_POS_SLOTS]; NUM_LEN_TO_POS_STATES],
    pub pos_special: [u16; NUM_FULL_DISTANCES - END_POS_MODEL_INDEX + 1], // 115
    pub pos_align: [u16; ALIGN_TABLE_SIZE],
    pub match_len: LenModel,
    pub rep_len: LenModel,
    pub lit_probs: [u16; MAX_LIT_PROBS],
}

impl LzmaModels {
    pub const fn new() -> Self {
        Self {
            is_match: [[0; NUM_POS_STATES_MAX]; NUM_STATES],
            is_rep: [0; NUM_STATES],
            is_rep_g0: [0; NUM_STATES],
            is_rep_g1: [0; NUM_STATES],
            is_rep_g2: [0; NUM_STATES],
            is_rep0_long: [[0; NUM_POS_STATES_MAX]; NUM_STATES],
            pos_slot: [[0; NUM_POS_SLOTS]; NUM_LEN_TO_POS_STATES],
            pos_special: [0; NUM_FULL_DISTANCES - END_POS_MODEL_INDEX + 1],
            pos_align: [0; ALIGN_TABLE_SIZE],
            match_len: LenModel::new(),
            rep_len: LenModel::new(),
            lit_probs: [0; MAX_LIT_PROBS],
        }
    }

    pub fn reset(&mut self, props: LzmaProps) {
        let mut s = 0usize;
        while s < NUM_STATES {
            self.is_rep[s] = PROB_INIT;
            self.is_rep_g0[s] = PROB_INIT;
            self.is_rep_g1[s] = PROB_INIT;
            self.is_rep_g2[s] = PROB_INIT;
            let mut ps = 0usize;
            while ps < NUM_POS_STATES_MAX {
                self.is_match[s][ps] = PROB_INIT;
                self.is_rep0_long[s][ps] = PROB_INIT;
                ps += 1;
            }
            s += 1;
        }
        let mut ls = 0usize;
        while ls < NUM_LEN_TO_POS_STATES {
            let mut slot = 0usize;
            while slot < NUM_POS_SLOTS {
                self.pos_slot[ls][slot] = PROB_INIT;
                slot += 1;
            }
            ls += 1;
        }
        let mut i = 0usize;
        while i < self.pos_special.len() {
            self.pos_special[i] = PROB_INIT;
            i += 1;
        }
        let mut a = 0usize;
        while a < ALIGN_TABLE_SIZE {
            self.pos_align[a] = PROB_INIT;
            a += 1;
        }
        self.match_len.reset();
        self.rep_len.reset();

        let lit_count = props.num_lit_states() * LIT_CODER_SIZE;
        let mut l = 0usize;
        while l < lit_count {
            self.lit_probs[l] = PROB_INIT;
            l += 1;
        }
    }

    #[inline]
    pub fn lit_offset(props: LzmaProps, pos: usize, prev_byte: u8) -> usize {
        let hi = (pos & props.lp_mask()) << (props.lc as usize);
        let lo = (prev_byte as usize) >> (8 - (props.lc as usize));
        (hi + lo) * LIT_CODER_SIZE
    }

    pub fn encode_literal(
        &mut self,
        rc: &mut RangeEncoder,
        props: LzmaProps,
        pos: usize,
        prev_byte: u8,
        byte: u8,
        is_char_state: bool,
        match_byte: u8,
    ) {
        let base = Self::lit_offset(props, pos, prev_byte);
        let probs = &mut self.lit_probs[base..base + LIT_CODER_SIZE];
        let mut symbol = 1usize;
        if is_char_state {
            let mut i = 8u32;
            while i > 0 {
                i -= 1;
                let bit = ((byte >> i) & 1) as u32;
                rc.encode_bit(&mut probs[symbol], bit);
                symbol = (symbol << 1) | (bit as usize);
            }
        } else {
            let mut mb = match_byte;
            let mut same = true;
            let mut i = 8u32;
            while i > 0 {
                i -= 1;
                let bit = ((byte >> i) & 1) as usize;
                if same {
                    let mbit = ((mb >> 7) & 1) as usize;
                    mb <<= 1;
                    let ctx = ((1 + mbit) << 8) + symbol;
                    rc.encode_bit(&mut probs[ctx], bit as u32);
                    symbol = (symbol << 1) | bit;
                    if mbit != bit {
                        same = false;
                    }
                } else {
                    rc.encode_bit(&mut probs[symbol], bit as u32);
                    symbol = (symbol << 1) | bit;
                }
            }
        }
    }

    pub fn decode_literal(
        &mut self,
        rc: &mut RangeDecoder,
        props: LzmaProps,
        pos: usize,
        prev_byte: u8,
        is_char_state: bool,
        match_byte: u8,
    ) -> u8 {
        let base = Self::lit_offset(props, pos, prev_byte);
        let probs = &mut self.lit_probs[base..base + LIT_CODER_SIZE];
        let mut symbol = 1usize;
        if is_char_state {
            while symbol < 0x100 {
                let bit = rc.decode_bit(&mut probs[symbol]) as usize;
                symbol = (symbol << 1) | bit;
            }
        } else {
            let mut mb = match_byte;
            while symbol < 0x100 {
                let mbit = ((mb >> 7) & 1) as usize;
                mb <<= 1;
                let bit = rc.decode_bit(&mut probs[((1 + mbit) << 8) + symbol]) as usize;
                symbol = (symbol << 1) | bit;
                if mbit != bit {
                    while symbol < 0x100 {
                        let b = rc.decode_bit(&mut probs[symbol]) as usize;
                        symbol = (symbol << 1) | b;
                    }
                    break;
                }
            }
        }
        (symbol & 0xFF) as u8
    }

    pub fn price_literal(
        &self,
        props: LzmaProps,
        pos: usize,
        prev_byte: u8,
        byte: u8,
        is_char_state: bool,
        match_byte: u8,
    ) -> u32 {
        let base = Self::lit_offset(props, pos, prev_byte);
        let probs = &self.lit_probs[base..base + LIT_CODER_SIZE];
        let mut symbol = 1usize;
        let mut price = 0u32;
        if is_char_state {
            let mut i = 8u32;
            while i > 0 {
                i -= 1;
                let bit = ((byte >> i) & 1) as u32;
                price += get_bit_price(probs[symbol], bit);
                symbol = (symbol << 1) | (bit as usize);
            }
        } else {
            let mut mb = match_byte;
            let mut same = true;
            let mut i = 8u32;
            while i > 0 {
                i -= 1;
                let bit = ((byte >> i) & 1) as usize;
                if same {
                    let mbit = ((mb >> 7) & 1) as usize;
                    mb <<= 1;
                    let ctx = ((1 + mbit) << 8) + symbol;
                    price += get_bit_price(probs[ctx], bit as u32);
                    symbol = (symbol << 1) | bit;
                    if mbit != bit {
                        same = false;
                    }
                } else {
                    price += get_bit_price(probs[symbol], bit as u32);
                    symbol = (symbol << 1) | bit;
                }
            }
        }
        price
    }

    pub fn encode_distance(&mut self, rc: &mut RangeEncoder, len: usize, dist: u32) {
        let len_state = len_to_pos_state(len);
        let pos_slot = get_pos_slot(dist);
        rc.encode_bit_tree(&mut self.pos_slot[len_state], 6, pos_slot as u32);
        if pos_slot >= START_POS_MODEL_INDEX {
            let footer_bits = ((pos_slot >> 1) - 1) as u32;
            let base = ((2 | (pos_slot & 1)) << footer_bits) as u32;
            let dist_reduced = dist - base;
            if pos_slot < END_POS_MODEL_INDEX {
                rc.encode_bit_tree_reverse(
                    &mut self.pos_special,
                    (base as usize) - pos_slot,
                    footer_bits,
                    dist_reduced,
                );
            } else {
                rc.encode_direct_bits(dist_reduced >> NUM_ALIGN_BITS, footer_bits - NUM_ALIGN_BITS as u32);
                rc.encode_bit_tree_reverse(
                    &mut self.pos_align,
                    0,
                    NUM_ALIGN_BITS as u32,
                    dist_reduced & ((ALIGN_TABLE_SIZE - 1) as u32),
                );
            }
        }
    }

    pub fn decode_distance(&mut self, rc: &mut RangeDecoder, len: usize) -> u32 {
        let len_state = len_to_pos_state(len);
        let pos_slot = rc.decode_bit_tree(&mut self.pos_slot[len_state], 6) as usize;
        if pos_slot < START_POS_MODEL_INDEX {
            return pos_slot as u32;
        }
        let footer_bits = ((pos_slot >> 1) - 1) as u32;
        let base = ((2 | (pos_slot & 1)) << footer_bits) as u32;
        if pos_slot < END_POS_MODEL_INDEX {
            base + rc.decode_bit_tree_reverse(
                &mut self.pos_special,
                (base as usize) - pos_slot,
                footer_bits,
            )
        } else {
            let direct = rc.decode_direct_bits(footer_bits - NUM_ALIGN_BITS as u32) << NUM_ALIGN_BITS;
            let align = rc.decode_bit_tree_reverse(&mut self.pos_align, 0, NUM_ALIGN_BITS as u32);
            base + direct + align
        }
    }

    pub fn price_distance(&self, len: usize, dist: u32) -> u32 {
        let len_state = len_to_pos_state(len);
        let pos_slot = get_pos_slot(dist);
        let mut price = bit_tree_price(&self.pos_slot[len_state], 6, pos_slot as u32);
        if pos_slot >= START_POS_MODEL_INDEX {
            let footer_bits = ((pos_slot >> 1) - 1) as u32;
            let base = ((2 | (pos_slot & 1)) << footer_bits) as u32;
            let dist_reduced = dist - base;
            if pos_slot < END_POS_MODEL_INDEX {
                price += bit_tree_reverse_price(
                    &self.pos_special,
                    (base as usize) - pos_slot,
                    footer_bits,
                    dist_reduced,
                );
            } else {
                price += (footer_bits - NUM_ALIGN_BITS as u32) << BIT_PRICE_SHIFT_BITS;
                price += bit_tree_reverse_price(
                    &self.pos_align,
                    0,
                    NUM_ALIGN_BITS as u32,
                    dist_reduced & ((ALIGN_TABLE_SIZE - 1) as u32),
                );
            }
        }
        price
    }
}
