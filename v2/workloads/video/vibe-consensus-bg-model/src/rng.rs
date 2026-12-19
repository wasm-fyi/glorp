/// Deterministic Xorshift64 / Xorshift32 PRNG for ViBe reservoir initialization,
/// 1/phi subsampling, and 8-connected spatial neighbor propagation.
pub struct Xorshift64 {
    state: u64,
}

impl Xorshift64 {
    #[inline(always)]
    pub const fn new(seed: u64) -> Self {
        Self {
            state: if seed == 0 { 0x9E37_79B9_7F4A_7C15 } else { seed },
        }
    }

    #[inline(always)]
    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.state;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.state = x;
        x
    }

    #[inline(always)]
    pub fn next_u32(&mut self) -> u32 {
        (self.next_u64() >> 32) as u32
    }

    #[inline(always)]
    pub fn next_bounded(&mut self, bound: u32) -> usize {
        // Fast Lemire range reduction
        (((self.next_u32() as u64) * (bound as u64)) >> 32) as usize
    }
}

pub const NEIGHBOR_OFFSETS: [(isize, isize); 8] = [
    (-1, -1),
    (0, -1),
    (1, -1),
    (-1, 0),
    (1, 0),
    (-1, 1),
    (0, 1),
    (1, 1),
];
