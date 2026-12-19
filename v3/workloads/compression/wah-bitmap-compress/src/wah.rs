use smallvec::SmallVec;

pub const FILL_BIT: u64 = 1u64 << 63;
pub const ONE_BIT: u64 = 1u64 << 62;
pub const LEN_MASK: u64 = (1u64 << 62) - 1;
pub const LIT_MASK: u64 = (1u64 << 63) - 1;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WahBitmap {
    pub words: Vec<u64>,
    pub raw_word_count: u64,
}

impl WahBitmap {
    pub fn from_raw_63bit_words(raw: &[u64]) -> Self {
        let mut words: Vec<u64> = Vec::new();
        for &w in raw {
            let v = w & LIT_MASK;
            push_word(&mut words, v, 1);
        }
        Self {
            words,
            raw_word_count: raw.len() as u64,
        }
    }

    pub fn from_sorted_ids(ids: &[u64], total_raw_words: u64) -> Self {
        let mut words: Vec<u64> = Vec::new();
        let mut cur_word_idx: u64 = 0;
        let mut acc: u64 = 0;
        let mut has_acc = false;

        for &id in ids {
            let widx = id / 63;
            let bit = (id % 63) as u32;
            if !has_acc {
                if widx > cur_word_idx {
                    push_word(&mut words, 0, widx - cur_word_idx);
                }
                cur_word_idx = widx;
                acc = 1u64 << bit;
                has_acc = true;
            } else if widx == cur_word_idx {
                acc |= 1u64 << bit;
            } else {
                push_word(&mut words, acc, 1);
                let gap = widx - cur_word_idx - 1;
                if gap > 0 {
                    push_word(&mut words, 0, gap);
                }
                cur_word_idx = widx;
                acc = 1u64 << bit;
            }
        }
        if has_acc {
            push_word(&mut words, acc, 1);
            cur_word_idx += 1;
        }
        if cur_word_idx < total_raw_words {
            push_word(&mut words, 0, total_raw_words - cur_word_idx);
        }
        Self {
            words,
            raw_word_count: total_raw_words,
        }
    }

    pub fn decode_raw(&self) -> Vec<u64> {
        let mut out = Vec::with_capacity(self.raw_word_count as usize);
        for &w in &self.words {
            if (w & FILL_BIT) != 0 {
                let len = (w & LEN_MASK) as usize;
                let fill = if (w & ONE_BIT) != 0 { LIT_MASK } else { 0u64 };
                out.resize(out.len() + len, fill);
            } else {
                out.push(w & LIT_MASK);
            }
        }
        out
    }

    pub fn popcount(&self) -> u64 {
        let mut total = 0u64;
        for &w in &self.words {
            if (w & FILL_BIT) != 0 {
                if (w & ONE_BIT) != 0 {
                    total += (w & LEN_MASK) * 63;
                }
            } else {
                total += (w & LIT_MASK).count_ones() as u64;
            }
        }
        total
    }

    pub fn compressed_and(&self, other: &Self) -> Self {
        compressed_binop(self, other, |a, b| a & b)
    }

    pub fn compressed_or(&self, other: &Self) -> Self {
        compressed_binop(self, other, |a, b| a | b)
    }

    pub fn compressed_xor(&self, other: &Self) -> Self {
        compressed_binop(self, other, |a, b| a ^ b)
    }

    pub fn histogram(&self) -> SmallVec<[u32; 3]> {
        let mut h: SmallVec<[u32; 3]> = smallvec::smallvec![0, 0, 0];
        for &w in &self.words {
            if (w & FILL_BIT) != 0 {
                if (w & ONE_BIT) != 0 {
                    h[1] += 1;
                } else {
                    h[0] += 1;
                }
            } else {
                h[2] += 1;
            }
        }
        h
    }
}

#[inline]
pub fn push_word(words: &mut Vec<u64>, bits63: u64, run_len: u64) {
    if run_len == 0 {
        return;
    }
    if bits63 == 0 || bits63 == LIT_MASK {
        let w = FILL_BIT | (if bits63 == LIT_MASK { ONE_BIT } else { 0 }) | run_len;
        if let Some(last) = words.last_mut() {
            if (*last & FILL_BIT) != 0 && (*last & ONE_BIT) == (w & ONE_BIT) {
                *last += run_len;
                return;
            }
        }
        words.push(w);
    } else {
        for _ in 0..run_len {
            words.push(bits63);
        }
    }
}

struct WahCursor<'a> {
    words: &'a [u64],
    idx: usize,
    cur: u64,
    rem: u64,
}

impl<'a> WahCursor<'a> {
    fn new(words: &'a [u64]) -> Self {
        Self {
            words,
            idx: 0,
            cur: 0,
            rem: 0,
        }
    }

    fn ensure(&mut self) -> bool {
        if self.rem > 0 {
            return true;
        }
        if self.idx >= self.words.len() {
            return false;
        }
        let w = self.words[self.idx];
        self.idx += 1;
        if (w & FILL_BIT) != 0 {
            self.rem = w & LEN_MASK;
            self.cur = if (w & ONE_BIT) != 0 { LIT_MASK } else { 0 };
        } else {
            self.rem = 1;
            self.cur = w & LIT_MASK;
        }
        true
    }
}

fn compressed_binop<F: Fn(u64, u64) -> u64>(a: &WahBitmap, b: &WahBitmap, f: F) -> WahBitmap {
    let mut ca = WahCursor::new(&a.words);
    let mut cb = WahCursor::new(&b.words);
    let mut out: Vec<u64> = Vec::new();
    while ca.ensure() && cb.ensure() {
        let take = ca.rem.min(cb.rem);
        let res = f(ca.cur, cb.cur) & LIT_MASK;
        push_word(&mut out, res, take);
        ca.rem -= take;
        cb.rem -= take;
    }
    WahBitmap {
        words: out,
        raw_word_count: a.raw_word_count.min(b.raw_word_count),
    }
}
