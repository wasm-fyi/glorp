//! Screen-space 32x32 Blue-Noise permutation tile (Mitchell-style best-candidate + hash)
//! for decorrelating per-pixel Owen scrambling seeds in low-discrepancy path tracing.

use alloc::vec;
use alloc::vec::Vec;
use crate::qmc::hash_u32;

pub const BN_SIZE: usize = 32;

pub struct BlueNoiseTile {
    pub seeds: Vec<u32>,
}

impl BlueNoiseTile {
    /// Build a 32x32 toroidal blue-noise rank matrix via Mitchell's best-candidate algorithm,
    /// then convert ranks to decorrelated 32-bit Owen scramble seeds.
    pub fn generate() -> Self {
        let n = BN_SIZE * BN_SIZE;
        let mut points: Vec<(i32, i32)> = Vec::with_capacity(n);
        let mut used = vec![false; n];
        let mut seeds = vec![0u32; n];

        let mut rng = 0x517cc1b727220a95u64;
        let mut next_u32 = || -> u32 {
            rng = rng.wrapping_add(0x9e3779b97f4a7c15u64);
            let mut z = rng;
            z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9u64);
            z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111ebu64);
            ((z ^ (z >> 31)) >> 32) as u32
        };

        // Place first 256 ranks via toroidal Mitchell best-candidate, then hash-fill remaining
        let mut rank = 0u32;
        while (rank as usize) < n {
            let candidates = if rank < 256 { 12 } else { 4 };
            let mut best_idx = 0usize;
            let mut best_d2 = -1i32;

            for _ in 0..candidates {
                let mut idx = (next_u32() as usize) % n;
                while used[idx] {
                    idx = (idx + 1) % n;
                }
                let cx = (idx % BN_SIZE) as i32;
                let cy = (idx / BN_SIZE) as i32;

                let mut min_d2 = i32::MAX;
                let start = points.len().saturating_sub(48);
                for &(px, py) in &points[start..] {
                    let mut dx = (cx - px).abs();
                    let mut dy = (cy - py).abs();
                    if dx > (BN_SIZE as i32 / 2) {
                        dx = BN_SIZE as i32 - dx;
                    }
                    if dy > (BN_SIZE as i32 / 2) {
                        dy = BN_SIZE as i32 - dy;
                    }
                    let d2 = dx * dx + dy * dy;
                    if d2 < min_d2 {
                        min_d2 = d2;
                    }
                }
                if points.is_empty() || min_d2 > best_d2 {
                    best_d2 = min_d2;
                    best_idx = idx;
                }
            }

            used[best_idx] = true;
            points.push(((best_idx % BN_SIZE) as i32, (best_idx / BN_SIZE) as i32));
            seeds[best_idx] = hash_u32(rank.wrapping_mul(0x9e3779b1u32) ^ 0x243f6a88u32);
            rank += 1;
        }

        Self { seeds }
    }

    #[inline]
    pub fn pixel_seed(&self, px: u32, py: u32) -> u32 {
        let tx = (px as usize) & (BN_SIZE - 1);
        let ty = (py as usize) & (BN_SIZE - 1);
        self.seeds[ty * BN_SIZE + tx]
    }
}
