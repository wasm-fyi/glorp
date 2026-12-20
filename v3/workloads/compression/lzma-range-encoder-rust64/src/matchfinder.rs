use crate::state::{DICT_SIZE, MATCH_MAX_LEN};

const HASH2_BITS: usize = 10;
const HASH2_SIZE: usize = 1 << HASH2_BITS;
const HASH2_MASK: usize = HASH2_SIZE - 1;

const HASH3_BITS: usize = 13;
const HASH3_SIZE: usize = 1 << HASH3_BITS;
const HASH3_MASK: usize = HASH3_SIZE - 1;

const HASH4_BITS: usize = 14;
const HASH4_SIZE: usize = 1 << HASH4_BITS;
const HASH4_MASK: usize = HASH4_SIZE - 1;

const DICT_MASK: usize = DICT_SIZE - 1;
const NONE_POS: u32 = u32::MAX;
const MAX_CHAIN_DEPTH: usize = 40;
pub const NICE_LEN: usize = 64;
pub const MAX_MATCH_CANDIDATES: usize = 32;

#[derive(Clone, Copy)]
pub struct Match {
    pub len: usize,
    pub dist: u32, // 0-based distance (offset - 1)
}

impl Match {
    pub const fn empty() -> Self {
        Self { len: 0, dist: 0 }
    }
}

/// HC4 (2-byte / 3-byte / 4-byte hash-chain) sliding-window matchfinder
pub struct HashChainMatchFinder {
    hash2: [u32; HASH2_SIZE],
    hash3: [u32; HASH3_SIZE],
    hash4: [u32; HASH4_SIZE],
    prev: [u32; DICT_SIZE],
}

impl HashChainMatchFinder {
    pub const fn new() -> Self {
        Self {
            hash2: [0; HASH2_SIZE],
            hash3: [0; HASH3_SIZE],
            hash4: [0; HASH4_SIZE],
            prev: [0; DICT_SIZE],
        }
    }

    pub fn reset(&mut self) {
        let mut i = 0usize;
        while i < HASH2_SIZE {
            self.hash2[i] = NONE_POS;
            i += 1;
        }
        let mut j = 0usize;
        while j < HASH3_SIZE {
            self.hash3[j] = NONE_POS;
            j += 1;
        }
        let mut k = 0usize;
        while k < HASH4_SIZE {
            self.hash4[k] = NONE_POS;
            k += 1;
        }
        let mut m = 0usize;
        while m < DICT_SIZE {
            self.prev[m] = NONE_POS;
            m += 1;
        }
    }

    #[inline]
    fn calc_hash2(b0: u8, b1: u8) -> usize {
        let v = (b0 as u32) | ((b1 as u32) << 8);
        ((v.wrapping_mul(0x9E37_79B1)) >> (32 - HASH2_BITS)) as usize & HASH2_MASK
    }

    #[inline]
    fn calc_hash3(b0: u8, b1: u8, b2: u8) -> usize {
        let v = (b0 as u32) | ((b1 as u32) << 8) | ((b2 as u32) << 16);
        ((v.wrapping_mul(0x1E35_A7BD)) >> (32 - HASH3_BITS)) as usize & HASH3_MASK
    }

    #[inline]
    fn calc_hash4(b0: u8, b1: u8, b2: u8, b3: u8) -> usize {
        let v = (b0 as u32)
            | ((b1 as u32) << 8)
            | ((b2 as u32) << 16)
            | ((b3 as u32) << 24);
        ((v.wrapping_mul(0x85EB_CA6B)) >> (32 - HASH4_BITS)) as usize & HASH4_MASK
    }

    /// Insert position `pos` into the hash tables without searching the chain.
    pub fn skip(&mut self, input: &[u8], pos: usize) {
        let rem = input.len() - pos;
        if rem < 2 {
            return;
        }
        let h2 = Self::calc_hash2(input[pos], input[pos + 1]);
        self.hash2[h2] = pos as u32;
        if rem < 3 {
            return;
        }
        let h3 = Self::calc_hash3(input[pos], input[pos + 1], input[pos + 2]);
        self.hash3[h3] = pos as u32;
        if rem < 4 {
            return;
        }
        let h4 = Self::calc_hash4(input[pos], input[pos + 1], input[pos + 2], input[pos + 3]);
        self.prev[pos & DICT_MASK] = self.hash4[h4];
        self.hash4[h4] = pos as u32;
    }

    /// Insert `pos` and return strictly-increasing-length match candidates in `out`.
    pub fn find_matches(
        &mut self,
        input: &[u8],
        pos: usize,
        out: &mut [Match; MAX_MATCH_CANDIDATES],
    ) -> usize {
        let rem = input.len() - pos;
        if rem < 2 {
            return 0;
        }
        let max_len = if rem < MATCH_MAX_LEN { rem } else { MATCH_MAX_LEN };
        let limit_pos = if pos > DICT_SIZE { pos - DICT_SIZE } else { 0 };

        let mut count = 0usize;
        let mut best_len = 1usize;

        // 2-byte direct hash probe
        let h2 = Self::calc_hash2(input[pos], input[pos + 1]);
        let cand2 = self.hash2[h2];
        self.hash2[h2] = pos as u32;
        if cand2 != NONE_POS {
            let cp = cand2 as usize;
            if cp >= limit_pos && cp < pos && input[cp] == input[pos] && input[cp + 1] == input[pos + 1] {
                let mut l = 2usize;
                while l < max_len && input[cp + l] == input[pos + l] {
                    l += 1;
                }
                best_len = l;
                out[count] = Match {
                    len: l,
                    dist: (pos - cp - 1) as u32,
                };
                count += 1;
            }
        }

        if rem < 3 {
            return count;
        }

        // 3-byte direct hash probe
        let h3 = Self::calc_hash3(input[pos], input[pos + 1], input[pos + 2]);
        let cand3 = self.hash3[h3];
        self.hash3[h3] = pos as u32;
        if cand3 != NONE_POS {
            let cp = cand3 as usize;
            if cp >= limit_pos
                && cp < pos
                && input[cp] == input[pos]
                && input[cp + 1] == input[pos + 1]
                && input[cp + 2] == input[pos + 2]
            {
                let mut l = 3usize;
                while l < max_len && input[cp + l] == input[pos + l] {
                    l += 1;
                }
                if l > best_len && count < MAX_MATCH_CANDIDATES {
                    best_len = l;
                    out[count] = Match {
                        len: l,
                        dist: (pos - cp - 1) as u32,
                    };
                    count += 1;
                }
            }
        }

        if rem < 4 {
            return count;
        }

        // 4-byte hash-chain walk
        let h4 = Self::calc_hash4(input[pos], input[pos + 1], input[pos + 2], input[pos + 3]);
        let mut cur = self.hash4[h4];
        self.prev[pos & DICT_MASK] = cur;
        self.hash4[h4] = pos as u32;

        let mut depth = 0usize;
        while cur != NONE_POS && depth < MAX_CHAIN_DEPTH && best_len < max_len {
            let cp = cur as usize;
            if cp < limit_pos || cp >= pos {
                break;
            }
            if input[cp + best_len] == input[pos + best_len]
                && input[cp] == input[pos]
                && input[cp + 1] == input[pos + 1]
                && input[cp + 2] == input[pos + 2]
                && input[cp + 3] == input[pos + 3]
            {
                let mut l = 4usize;
                while l < max_len && input[cp + l] == input[pos + l] {
                    l += 1;
                }
                if l > best_len && count < MAX_MATCH_CANDIDATES {
                    best_len = l;
                    out[count] = Match {
                        len: l,
                        dist: (pos - cp - 1) as u32,
                    };
                    count += 1;
                    if best_len >= NICE_LEN {
                        break;
                    }
                }
            }
            let next = self.prev[cp & DICT_MASK];
            if next >= cur {
                break;
            }
            cur = next;
            depth += 1;
        }

        count
    }
}
