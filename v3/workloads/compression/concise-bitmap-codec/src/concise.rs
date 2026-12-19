pub const MAX_LITERAL_NUM: u32 = 31;
pub const LITERAL_BIT: u32 = 0x8000_0000;
pub const ALL_ZEROS_LIT: u32 = 0x8000_0000;
pub const ALL_ONES_LIT: u32 = 0xFFFF_FFFF;
pub const FILL_TYPE_ONE: u32 = 0x4000_0000;
pub const COUNT_MASK: u32 = 0x01FF_FFFF; // 25 bits

#[inline]
pub fn is_literal(w: u32) -> bool {
    (w & LITERAL_BIT) != 0
}

#[inline]
pub fn is_one_fill(w: u32) -> bool {
    (w & FILL_TYPE_ONE) != 0
}

#[inline]
pub fn fill_flip_pos(w: u32) -> u32 {
    (w >> 25) & 0x1F
}

#[inline]
pub fn fill_word_count(w: u32) -> u32 {
    (w & COUNT_MASK) + 1
}

#[inline]
pub fn make_fill(one_fill: bool, flip_pos_1based: u32, block_count: u32) -> u32 {
    debug_assert!(block_count >= 1);
    let f = if one_fill { FILL_TYPE_ONE } else { 0 };
    f | ((flip_pos_1based & 0x1F) << 25) | ((block_count - 1) & COUNT_MASK)
}

#[inline]
pub fn single_zero_bit_pos(lit: u32) -> Option<u32> {
    let inverted = (!lit) & 0x7FFF_FFFF;
    if inverted != 0 && (inverted & (inverted - 1)) == 0 {
        Some(inverted.trailing_zeros() + 1)
    } else {
        None
    }
}

#[inline]
pub fn single_one_bit_pos(lit: u32) -> Option<u32> {
    let masked = lit & 0x7FFF_FFFF;
    if masked != 0 && (masked & (masked - 1)) == 0 {
        Some(masked.trailing_zeros() + 1)
    } else {
        None
    }
}

pub struct ConciseSet {
    pub words: Vec<u32>,
}

impl ConciseSet {
    pub fn new() -> Self {
        Self { words: Vec::new() }
    }

    /// Encode sorted strictly-increasing u32 integer set into CONCISE words.
    pub fn from_sorted_slice(ids: &[u32]) -> Self {
        let mut set = Self::new();
        if ids.is_empty() {
            return set;
        }
        let mut cur_block: u32 = ids[0] / MAX_LITERAL_NUM;
        let mut cur_lit: u32 = ALL_ZEROS_LIT;
        if cur_block > 0 {
            set.append_zero_blocks(cur_block);
        }

        for &id in ids {
            let blk = id / MAX_LITERAL_NUM;
            let bit = id % MAX_LITERAL_NUM;
            if blk != cur_block {
                set.append_literal(cur_lit);
                let gap = blk - cur_block - 1;
                if gap > 0 {
                    set.append_zero_blocks(gap);
                }
                cur_block = blk;
                cur_lit = ALL_ZEROS_LIT;
            }
            cur_lit |= 1u32 << bit;
        }
        set.append_literal(cur_lit);
        set
    }

    fn append_zero_blocks(&mut self, blocks: u32) {
        if blocks == 0 {
            return;
        }
        if let Some(&last) = self.words.last() {
            if !is_literal(last) && !is_one_fill(last) {
                let prev_cnt = fill_word_count(last);
                if prev_cnt + blocks <= COUNT_MASK + 1 {
                    let pos = fill_flip_pos(last);
                    *self.words.last_mut().unwrap() = make_fill(false, pos, prev_cnt + blocks);
                    return;
                }
            } else if is_literal(last) {
                if let Some(pos) = single_one_bit_pos(last) {
                    if blocks + 1 <= COUNT_MASK + 1 {
                        *self.words.last_mut().unwrap() = make_fill(false, pos, blocks + 1);
                        return;
                    }
                }
            }
        }
        self.words.push(make_fill(false, 0, blocks));
    }

    fn append_one_blocks(&mut self, blocks: u32) {
        if blocks == 0 {
            return;
        }
        if let Some(&last) = self.words.last() {
            if !is_literal(last) && is_one_fill(last) {
                let prev_cnt = fill_word_count(last);
                if prev_cnt + blocks <= COUNT_MASK + 1 {
                    let pos = fill_flip_pos(last);
                    *self.words.last_mut().unwrap() = make_fill(true, pos, prev_cnt + blocks);
                    return;
                }
            } else if is_literal(last) {
                if let Some(pos) = single_zero_bit_pos(last) {
                    if blocks + 1 <= COUNT_MASK + 1 {
                        *self.words.last_mut().unwrap() = make_fill(true, pos, blocks + 1);
                        return;
                    }
                }
            }
        }
        self.words.push(make_fill(true, 0, blocks));
    }

    pub fn append_literal(&mut self, lit: u32) {
        let w = lit | LITERAL_BIT;
        if w == ALL_ZEROS_LIT {
            self.append_zero_blocks(1);
        } else if w == ALL_ONES_LIT {
            self.append_one_blocks(1);
        } else {
            self.words.push(w);
        }
    }

    pub fn append_fill(&mut self, one_fill: bool, flip_pos: u32, blocks: u32) {
        if blocks == 0 {
            return;
        }
        if flip_pos == 0 {
            if one_fill {
                self.append_one_blocks(blocks);
            } else {
                self.append_zero_blocks(blocks);
            }
            return;
        }
        // First block is a mixed literal (single flipped bit), remaining (blocks - 1) are pure fill
        let first_lit = if one_fill {
            ALL_ONES_LIT ^ (1u32 << (flip_pos - 1))
        } else {
            ALL_ZEROS_LIT | (1u32 << (flip_pos - 1))
        };
        self.append_literal(first_lit);
        if blocks > 1 {
            if one_fill {
                self.append_one_blocks(blocks - 1);
            } else {
                self.append_zero_blocks(blocks - 1);
            }
        }
    }

    pub fn to_vec(&self) -> Vec<u32> {
        let mut out = Vec::new();
        let mut block_idx: u32 = 0;
        for &w in &self.words {
            if is_literal(w) {
                let mut bits = w & 0x7FFF_FFFF;
                let base = block_idx * MAX_LITERAL_NUM;
                while bits != 0 {
                    let tz = bits.trailing_zeros();
                    out.push(base + tz);
                    bits &= bits - 1;
                }
                block_idx += 1;
            } else {
                let one = is_one_fill(w);
                let pos = fill_flip_pos(w);
                let cnt = fill_word_count(w);
                if one {
                    // First block has 1s except optional flipped 0 at pos - 1
                    let mut first = 0x7FFF_FFFFu32;
                    if pos > 0 {
                        first &= !(1u32 << (pos - 1));
                    }
                    let base0 = block_idx * MAX_LITERAL_NUM;
                    let mut b = first;
                    while b != 0 {
                        let tz = b.trailing_zeros();
                        out.push(base0 + tz);
                        b &= b - 1;
                    }
                    for r in 1..cnt {
                        let base = (block_idx + r) * MAX_LITERAL_NUM;
                        for k in 0..MAX_LITERAL_NUM {
                            out.push(base + k);
                        }
                    }
                } else if pos > 0 {
                    out.push(block_idx * MAX_LITERAL_NUM + (pos - 1));
                }
                block_idx += cnt;
            }
        }
        out
    }

    pub fn total_blocks(&self) -> u32 {
        self.words
            .iter()
            .map(|&w| if is_literal(w) { 1 } else { fill_word_count(w) })
            .sum()
    }

    /// Composable CONCISE bitwise set operation (AND / OR / AND-NOT) directly over compressed runs
    pub fn combine(&self, other: &Self, op: BitOp) -> Self {
        let mut res = Self::new();
        let mut cur_a = WordCursor::new(&self.words);
        let mut cur_b = WordCursor::new(&other.words);

        while !cur_a.is_done() || !cur_b.is_done() {
            if cur_a.is_done() {
                match op {
                    BitOp::And | BitOp::AndNot => break,
                    BitOp::Or => {
                        let (is_lit, val, one, pos, cnt) = cur_b.consume_all_rem();
                        if is_lit {
                            res.append_literal(val);
                        } else {
                            res.append_fill(one, pos, cnt);
                        }
                        continue;
                    }
                }
            }
            if cur_b.is_done() {
                match op {
                    BitOp::And => break,
                    BitOp::Or | BitOp::AndNot => {
                        let (is_lit, val, one, pos, cnt) = cur_a.consume_all_rem();
                        if is_lit {
                            res.append_literal(val);
                        } else {
                            res.append_fill(one, pos, cnt);
                        }
                        continue;
                    }
                }
            }

            if cur_a.is_pure_fill() && cur_b.is_pure_fill() {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                let a_one = cur_a.fill_one;
                let b_one = cur_b.fill_one;
                let out_one = match op {
                    BitOp::And => a_one && b_one,
                    BitOp::Or => a_one || b_one,
                    BitOp::AndNot => a_one && !b_one,
                };
                res.append_fill(out_one, 0, take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else if cur_a.is_pure_fill() && !cur_a.fill_one && matches!(op, BitOp::And | BitOp::AndNot) {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                res.append_zero_blocks(take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else if cur_b.is_pure_fill() && !cur_b.fill_one && op == BitOp::And {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                res.append_zero_blocks(take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else if cur_a.is_pure_fill() && cur_a.fill_one && op == BitOp::Or {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                res.append_one_blocks(take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else if cur_b.is_pure_fill() && cur_b.fill_one && op == BitOp::Or {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                res.append_one_blocks(take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else if cur_b.is_pure_fill() && cur_b.fill_one && op == BitOp::AndNot {
                let take = cur_a.rem_blocks.min(cur_b.rem_blocks);
                res.append_zero_blocks(take);
                cur_a.advance(take);
                cur_b.advance(take);
            } else {
                // Consume 1 31-bit literal block from both cursors
                let la = cur_a.pop_literal();
                let lb = cur_b.pop_literal();
                let out_lit = match op {
                    BitOp::And => la & lb,
                    BitOp::Or => la | lb,
                    BitOp::AndNot => la & (!lb | LITERAL_BIT),
                };
                res.append_literal(out_lit);
            }
        }
        res
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BitOp {
    And,
    Or,
    AndNot,
}

struct WordCursor<'a> {
    words: &'a [u32],
    idx: usize,
    is_lit: bool,
    lit_val: u32,
    fill_one: bool,
    flip_pos: u32,
    rem_blocks: u32,
}

impl<'a> WordCursor<'a> {
    fn new(words: &'a [u32]) -> Self {
        let mut c = Self {
            words,
            idx: 0,
            is_lit: true,
            lit_val: 0,
            fill_one: false,
            flip_pos: 0,
            rem_blocks: 0,
        };
        c.load_next();
        c
    }

    fn is_done(&self) -> bool {
        self.rem_blocks == 0 && self.idx >= self.words.len()
    }

    fn is_pure_fill(&self) -> bool {
        !self.is_lit && self.flip_pos == 0 && self.rem_blocks > 0
    }

    fn load_next(&mut self) {
        if self.idx >= self.words.len() {
            self.rem_blocks = 0;
            return;
        }
        let w = self.words[self.idx];
        self.idx += 1;
        if is_literal(w) {
            self.is_lit = true;
            self.lit_val = w;
            self.rem_blocks = 1;
        } else {
            self.is_lit = false;
            self.fill_one = is_one_fill(w);
            self.flip_pos = fill_flip_pos(w);
            self.rem_blocks = fill_word_count(w);
        }
    }

    fn pop_literal(&mut self) -> u32 {
        let out = if self.is_lit {
            self.lit_val
        } else if self.flip_pos > 0 {
            let v = if self.fill_one {
                ALL_ONES_LIT ^ (1u32 << (self.flip_pos - 1))
            } else {
                ALL_ZEROS_LIT | (1u32 << (self.flip_pos - 1))
            };
            self.flip_pos = 0;
            v
        } else if self.fill_one {
            ALL_ONES_LIT
        } else {
            ALL_ZEROS_LIT
        };
        self.rem_blocks -= 1;
        if self.rem_blocks == 0 {
            self.load_next();
        }
        out
    }

    fn advance(&mut self, blocks: u32) {
        if blocks > 0 {
            self.flip_pos = 0;
        }
        self.rem_blocks -= blocks;
        if self.rem_blocks == 0 {
            self.load_next();
        }
    }

    fn consume_all_rem(&mut self) -> (bool, u32, bool, u32, u32) {
        let out = (self.is_lit, self.lit_val, self.fill_one, self.flip_pos, self.rem_blocks);
        self.rem_blocks = 0;
        self.load_next();
        out
    }
}

/// Compute equivalent WAH word count for compression-ratio comparison
pub fn wah_word_count(ids: &[u32]) -> usize {
    if ids.is_empty() {
        return 0;
    }
    let mut words = 0usize;
    let mut cur_blk = ids[0] / MAX_LITERAL_NUM;
    let mut cur_lit = 0u32;
    if cur_blk > 0 {
        words += 1;
    }
    for &id in ids {
        let blk = id / MAX_LITERAL_NUM;
        let bit = id % MAX_LITERAL_NUM;
        if blk != cur_blk {
            words += 1;
            if blk - cur_blk - 1 > 0 {
                words += 1;
            }
            cur_blk = blk;
            cur_lit = 0;
        }
        cur_lit |= 1u32 << bit;
    }
    if cur_lit != 0 {
        words += 1;
    }
    words
}
