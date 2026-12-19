use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::suffix::build_suffix_array;

pub const OCC_INTERVAL: usize = 64;
pub const SA_SAMPLE_RATE: usize = 16;

#[inline]
pub fn base_to_sym(b: u8) -> Option<usize> {
    match b {
        b'A' | b'a' => Some(0),
        b'C' | b'c' => Some(1),
        b'G' | b'g' => Some(2),
        b'T' | b't' => Some(3),
        _ => None,
    }
}

/// Compressed FM-index over DNA alphabet {$, A, C, G, T}:
/// - 2-bit packed BWT (`32` bases per `u64` word) + `dollar_pos`
/// - `c_table[sym]` cumulative counts for sym in {0=A, 1=C, 2=G, 3=T}
/// - 64bp-sampled `Occ` checkpoint table (`occ_checkpoints[cp][sym]`)
/// - Sampled Suffix Array (`SA_SAMPLE_RATE = 16`) for `locate()` coordinate recovery
pub struct FmIndex {
    pub len: usize,
    pub dollar_pos: usize,
    pub c_table: [u32; 4],
    pub bwt_words: Vec<u64>,
    pub occ_checkpoints: Vec<[u32; 4]>,
    pub sa_samples: Vec<u32>,
}

impl FmIndex {
    pub fn build(text: &[u8]) -> Self {
        let n = text.len();
        let sa = build_suffix_array(text);

        let num_words = (n + 31) / 32;
        let num_cp = (n / OCC_INTERVAL) + 1;
        let mut bwt_words = vec![0u64; num_words];
        let mut occ_checkpoints = vec![[0u32; 4]; num_cp];
        let mut counts = [0u32; 4];
        let mut dollar_pos = 0usize;

        let num_sa_samples = (n + SA_SAMPLE_RATE - 1) / SA_SAMPLE_RATE;
        let mut sa_samples = vec![0u32; num_sa_samples];

        for i in 0..n {
            if (i % OCC_INTERVAL) == 0 {
                occ_checkpoints[i / OCC_INTERVAL] = counts;
            }
            if (i % SA_SAMPLE_RATE) == 0 {
                sa_samples[i / SA_SAMPLE_RATE] = sa[i];
            }
            let s = sa[i] as usize;
            let ch = text[(s + n - 1) % n];
            if ch == b'$' {
                dollar_pos = i;
                // Store dummy 0 in packed word; `dollar_pos` is tracked explicitly
            } else if let Some(sym) = base_to_sym(ch) {
                counts[sym] += 1;
                let word_idx = i >> 5;
                let bit_off = (i & 31) << 1;
                bwt_words[word_idx] |= (sym as u64) << bit_off;
            }
        }
        if (n % OCC_INTERVAL) == 0 {
            occ_checkpoints[n / OCC_INTERVAL] = counts;
        }

        // '$' occupies row 0 in lexicographical order, so A starts at 1
        let mut c_table = [0u32; 4];
        let mut acc = 1u32;
        for sym in 0..4 {
            c_table[sym] = acc;
            acc += counts[sym];
        }

        Self {
            len: n,
            dollar_pos,
            c_table,
            bwt_words,
            occ_checkpoints,
            sa_samples,
        }
    }

    #[inline]
    fn bwt_sym_at(&self, pos: usize) -> Option<usize> {
        if pos == self.dollar_pos {
            return None;
        }
        let word = self.bwt_words[pos >> 5];
        let sym = ((word >> ((pos & 31) << 1)) & 3) as usize;
        Some(sym)
    }

    /// Computes Occ(sym, idx): occurrences of `sym` in `BWT[0 .. idx)`.
    pub fn occ(&self, sym: usize, idx: usize) -> u32 {
        let cp = idx / OCC_INTERVAL;
        let block_start = cp * OCC_INTERVAL;
        let mut total = self.occ_checkpoints[cp][sym];
        for pos in block_start..idx {
            if pos != self.dollar_pos {
                let w = self.bwt_words[pos >> 5];
                let s = ((w >> ((pos & 31) << 1)) & 3) as usize;
                if s == sym {
                    total += 1;
                }
            }
        }
        total
    }

    /// O(m) backward search returning half-open SA range `[sp, ep)` if found.
    pub fn backward_search(&self, pattern: &[u8]) -> Option<(usize, usize)> {
        if pattern.is_empty() {
            return Some((0, self.len));
        }
        let mut sp = 0usize;
        let mut ep = self.len;
        for &b in pattern.iter().rev() {
            let sym = base_to_sym(b)?;
            let c_base = self.c_table[sym] as usize;
            sp = c_base + self.occ(sym, sp) as usize;
            ep = c_base + self.occ(sym, ep) as usize;
            if sp >= ep {
                return None;
            }
        }
        Some((sp, ep))
    }

    pub fn count(&self, pattern: &[u8]) -> usize {
        match self.backward_search(pattern) {
            Some((sp, ep)) => ep - sp,
            None => 0,
        }
    }

    /// Resolves SA row `row` to its genomic text offset using sampled SA + LF backward stepping.
    pub fn resolve_sa(&self, mut row: usize) -> u32 {
        let mut steps = 0u32;
        while (row % SA_SAMPLE_RATE) != 0 {
            if row == self.dollar_pos {
                return steps;
            }
            let sym = match self.bwt_sym_at(row) {
                Some(s) => s,
                None => return steps,
            };
            row = self.c_table[sym] as usize + self.occ(sym, row) as usize;
            steps += 1;
        }
        let sampled = self.sa_samples[row / SA_SAMPLE_RATE] as usize;
        ((sampled + steps as usize) % self.len) as u32
    }

    /// Locates up to `max_hits` genomic offsets for `pattern` via backward search + SA walk.
    pub fn locate_into(&self, pattern: &[u8], out: &mut SmallVec<[u32; 16]>, max_hits: usize) -> usize {
        out.clear();
        let Some((sp, ep)) = self.backward_search(pattern) else {
            return 0;
        };
        let total = ep - sp;
        let limit = total.min(max_hits);
        for row in sp..(sp + limit) {
            out.push(self.resolve_sa(row));
        }
        total
    }
}
