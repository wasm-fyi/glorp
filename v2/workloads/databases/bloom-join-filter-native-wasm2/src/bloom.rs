use xxhash_rust::xxh3::xxh3_128;

pub const BLOOM_BITS: usize = 65536;
pub const BLOOM_WORDS: usize = BLOOM_BITS / 64;
pub const BLOOM_MASK: usize = BLOOM_BITS - 1;
pub const BLOOM_K: usize = 7;

/// Semi-join Bloom filter using Kirsch-Mitzenmacher double hashing over XXH3-128.
pub struct BloomFilter {
    words: [u64; BLOOM_WORDS],
}

impl BloomFilter {
    pub const fn new() -> Self {
        Self {
            words: [0u64; BLOOM_WORDS],
        }
    }

    pub fn clear(&mut self) {
        for w in self.words.iter_mut() {
            *w = 0;
        }
    }

    #[inline(always)]
    fn dual_hash(key: u64) -> (u64, u64) {
        let h128 = xxh3_128(&key.to_le_bytes());
        let h1 = h128 as u64;
        let h2 = ((h128 >> 64) as u64) | 1;
        (h1, h2)
    }

    #[inline]
    pub fn insert(&mut self, key: u64) {
        let (h1, h2) = Self::dual_hash(key);
        let mut i = 0usize;
        while i < BLOOM_K {
            let bit = (h1.wrapping_add((i as u64).wrapping_mul(h2)) as usize) & BLOOM_MASK;
            self.words[bit >> 6] |= 1u64 << (bit & 63);
            i += 1;
        }
    }

    #[inline]
    pub fn may_contain(&self, key: u64) -> bool {
        let (h1, h2) = Self::dual_hash(key);
        let mut i = 0usize;
        while i < BLOOM_K {
            let bit = (h1.wrapping_add((i as u64).wrapping_mul(h2)) as usize) & BLOOM_MASK;
            if ((self.words[bit >> 6] >> (bit & 63)) & 1) == 0 {
                return false;
            }
            i += 1;
        }
        true
    }

    pub fn digest(&self) -> u64 {
        let mut h = 14695981039346656037u64;
        for &w in self.words.iter() {
            h ^= w;
            h = h.wrapping_mul(1099511628211);
        }
        h
    }
}
