#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Logarithmic index mapping for DDSketch with relative accuracy parameter `alpha`.
/// Bucket index k = ceil(log_gamma(v)) where gamma = (1 + alpha) / (1 - alpha).
#[derive(Clone, Debug)]
pub struct LogarithmicMapping {
    pub gamma: f64,
    pub inv_ln_gamma: f64,
    pub multiplier: f64,
    pub min_possible: f64,
}

impl LogarithmicMapping {
    pub fn new(alpha: f64) -> Self {
        let gamma = (1.0 + alpha) / (1.0 - alpha);
        let ln_gamma = gamma.ln();
        let inv_ln_gamma = 1.0 / ln_gamma;
        let multiplier = 2.0 / (gamma + 1.0);
        Self {
            gamma,
            inv_ln_gamma,
            multiplier,
            min_possible: 1e-9,
        }
    }

    #[inline]
    pub fn index(&self, value: f64) -> i32 {
        let v = if value < self.min_possible {
            self.min_possible
        } else {
            value
        };
        let raw = v.ln() * self.inv_ln_gamma;
        raw.ceil() as i32
    }

    #[inline]
    pub fn value(&self, index: i32) -> f64 {
        self.gamma.powi(index) * self.multiplier * self.gamma
    }
}

/// Collapsing lowest dense bucket store with bounded capacity.
#[derive(Clone, Debug)]
pub struct CollapsingLowestDenseStore {
    pub bins: Vec<u64>,
    pub offset: i32,
    pub min_key: i32,
    pub max_key: i32,
    pub max_bins: usize,
    pub count: u64,
    pub collapsed: bool,
}

impl CollapsingLowestDenseStore {
    pub fn new(max_bins: usize) -> Self {
        Self {
            bins: Vec::new(),
            offset: 0,
            min_key: i32::MAX,
            max_key: i32::MIN,
            max_bins: max_bins.max(8),
            count: 0,
            collapsed: false,
        }
    }

    pub fn add(&mut self, key: i32, weight: u64) {
        if weight == 0 {
            return;
        }
        let idx = self.normalize(key);
        self.bins[idx] = self.bins[idx].saturating_add(weight);
        self.count = self.count.saturating_add(weight);
    }

    fn normalize(&mut self, key: i32) -> usize {
        if self.bins.is_empty() {
            self.bins.resize(64, 0);
            self.offset = key - 32;
            self.min_key = key;
            self.max_key = key;
            return 32;
        }

        if key < self.min_key {
            if self.collapsed {
                return 0;
            }
            let needed = (self.max_key - key + 1) as usize;
            if needed > self.max_bins {
                // Collapse lowest buckets beyond max_bins into bin 0
                let new_min = self.max_key - (self.max_bins as i32) + 1;
                let collapse_up_to = new_min.min(self.max_key);
                let mut collapsed_sum = 0u64;
                let start_i = (self.min_key - self.offset) as usize;
                let end_i = ((collapse_up_to - self.offset) as usize).min(self.bins.len());
                for b in &self.bins[start_i..end_i] {
                    collapsed_sum = collapsed_sum.saturating_add(*b);
                }
                self.shift_down_and_collapse(new_min, collapsed_sum);
                self.collapsed = true;
                return 0;
            }
            self.extend_range(key);
            self.min_key = key;
        } else if key > self.max_key {
            let needed = (key - self.min_key + 1) as usize;
            if needed > self.max_bins {
                let new_min = key - (self.max_bins as i32) + 1;
                let mut collapsed_sum = 0u64;
                let start_i = (self.min_key - self.offset).max(0) as usize;
                let cut_i = ((new_min - self.offset).max(0) as usize).min(self.bins.len());
                for b in &self.bins[start_i..cut_i] {
                    collapsed_sum = collapsed_sum.saturating_add(*b);
                }
                self.shift_down_and_collapse(new_min, collapsed_sum);
                self.collapsed = true;
            } else {
                self.extend_range(key);
            }
            self.max_key = key;
        }
        (key - self.offset) as usize
    }

    fn shift_down_and_collapse(&mut self, new_min: i32, collapsed_sum: u64) {
        let mut new_bins = vec![0u64; self.max_bins];
        new_bins[0] = collapsed_sum;
        for k in (new_min + 1)..=self.max_key {
            let old_idx = k - self.offset;
            if old_idx >= 0 && (old_idx as usize) < self.bins.len() {
                let dst = (k - new_min) as usize;
                if dst < new_bins.len() {
                    new_bins[dst] = self.bins[old_idx as usize];
                }
            }
        }
        self.bins = new_bins;
        self.offset = new_min;
        self.min_key = new_min;
    }

    fn extend_range(&mut self, key: i32) {
        if key < self.offset {
            let shift = (self.offset - key + 16) as usize;
            let new_len = (self.bins.len() + shift).min(self.max_bins);
            let mut new_bins = vec![0u64; new_len.max(self.bins.len() + shift)];
            for (i, &v) in self.bins.iter().enumerate() {
                new_bins[i + shift] = v;
            }
            self.bins = new_bins;
            self.offset -= shift as i32;
        } else {
            let idx = (key - self.offset) as usize;
            if idx >= self.bins.len() {
                let new_len = (idx + 32).max(self.bins.len() * 2);
                self.bins.resize(new_len, 0);
            }
        }
    }

    pub fn merge_from(&mut self, other: &Self) {
        if other.count == 0 {
            return;
        }
        for k in other.min_key..=other.max_key {
            let idx = (k - other.offset) as usize;
            if idx < other.bins.len() {
                let w = other.bins[idx];
                if w > 0 {
                    self.add(k, w);
                }
            }
        }
    }

    pub fn key_at_rank(&self, target_rank: u64) -> i32 {
        let mut acc = 0u64;
        for k in self.min_key..=self.max_key {
            let idx = (k - self.offset) as usize;
            if idx < self.bins.len() {
                acc += self.bins[idx];
                if acc > target_rank {
                    return k;
                }
            }
        }
        self.max_key
    }

    /// Vectorized non-zero bucket density and prefix-block summary using Wasm 3.0 relaxed-SIMD.
    pub fn simd_bucket_signature(&self) -> u64 {
        if self.bins.is_empty() {
            return 0;
        }
        let start = (self.min_key - self.offset).max(0) as usize;
        let end = ((self.max_key - self.offset + 1).max(0) as usize).min(self.bins.len());
        let slice = &self.bins[start..end];

        #[cfg(target_arch = "wasm32")]
        {
            let mut acc = i32x4_splat(0x1357_2468u32 as i32);
            let mut nonzero_lanes = i32x4_splat(0);
            let ones = i32x4_splat(1);
            let zeros = i32x4_splat(0);
            let mut i = 0usize;
            while i + 4 <= slice.len() {
                let v = i32x4(
                    (slice[i] as i32).wrapping_add((slice[i] >> 32) as i32),
                    (slice[i + 1] as i32).wrapping_add((slice[i + 1] >> 32) as i32),
                    (slice[i + 2] as i32).wrapping_add((slice[i + 2] >> 32) as i32),
                    (slice[i + 3] as i32).wrapping_add((slice[i + 3] >> 32) as i32),
                );
                let nz_mask = i32x4_gt(v, zeros);
                let inc = i32x4_relaxed_laneselect(ones, zeros, nz_mask);
                nonzero_lanes = i32x4_add(nonzero_lanes, inc);
                acc = v128_xor(
                    i32x4_add(acc, i32x4_relaxed_laneselect(v, ones, nz_mask)),
                    i32x4_shl(acc, 5),
                );
                i += 4;
            }
            let mut h = (i32x4_extract_lane::<0>(acc) as u32 as u64)
                | ((i32x4_extract_lane::<1>(acc) as u32 as u64) << 32);
            h ^= ((i32x4_extract_lane::<2>(acc) as u32 as u64) << 16)
                ^ (i32x4_extract_lane::<3>(acc) as u32 as u64);
            let nz_total = i32x4_extract_lane::<0>(nonzero_lanes)
                + i32x4_extract_lane::<1>(nonzero_lanes)
                + i32x4_extract_lane::<2>(nonzero_lanes)
                + i32x4_extract_lane::<3>(nonzero_lanes);
            h = h.wrapping_mul(0x9E37_79B9_7F4A_7C15).wrapping_add(nz_total as u64);
            for &rem in &slice[i..] {
                h ^= rem.wrapping_mul(0xBF58_476D_1CE4_E5B9);
            }
            return h;
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut h = 0u64;
            for &b in slice {
                h = h.wrapping_mul(1099511628211) ^ b;
            }
            h
        }
    }
}

/// Complete DDSketch supporting positive/negative/zero values and bounded relative error.
pub struct DDSketch {
    pub mapping: LogarithmicMapping,
    pub pos_store: CollapsingLowestDenseStore,
    pub neg_store: CollapsingLowestDenseStore,
    pub zero_count: u64,
    pub min_val: f64,
    pub max_val: f64,
    pub sum_val: f64,
}

impl DDSketch {
    pub fn new(alpha: f64, max_buckets: usize) -> Self {
        Self {
            mapping: LogarithmicMapping::new(alpha),
            pos_store: CollapsingLowestDenseStore::new(max_buckets),
            neg_store: CollapsingLowestDenseStore::new(max_buckets),
            zero_count: 0,
            min_val: f64::INFINITY,
            max_val: f64::NEG_INFINITY,
            sum_val: 0.0,
        }
    }

    pub fn add(&mut self, value: f64) {
        if !value.is_finite() {
            return;
        }
        if value < self.min_val {
            self.min_val = value;
        }
        if value > self.max_val {
            self.max_val = value;
        }
        self.sum_val += value;

        if value > self.mapping.min_possible {
            let k = self.mapping.index(value);
            self.pos_store.add(k, 1);
        } else if value < -self.mapping.min_possible {
            let k = self.mapping.index(-value);
            self.neg_store.add(k, 1);
        } else {
            self.zero_count += 1;
        }
    }

    pub fn total_count(&self) -> u64 {
        self.neg_store.count + self.zero_count + self.pos_store.count
    }

    pub fn merge(&mut self, other: &Self) {
        self.pos_store.merge_from(&other.pos_store);
        self.neg_store.merge_from(&other.neg_store);
        self.zero_count = self.zero_count.saturating_add(other.zero_count);
        if other.min_val < self.min_val {
            self.min_val = other.min_val;
        }
        if other.max_val > self.max_val {
            self.max_val = other.max_val;
        }
        self.sum_val += other.sum_val;
    }

    pub fn quantile(&self, q: f64) -> f64 {
        let total = self.total_count();
        if total == 0 {
            return 0.0;
        }
        let q_clamped = q.clamp(0.0, 1.0);
        if q_clamped == 0.0 {
            return self.min_val;
        }
        if q_clamped == 1.0 {
            return self.max_val;
        }
        let rank = (q_clamped * ((total - 1) as f64)).floor() as u64;
        if rank < self.neg_store.count {
            let rev_rank = self.neg_store.count - 1 - rank;
            let k = self.neg_store.key_at_rank(rev_rank);
            -self.mapping.value(k)
        } else if rank < self.neg_store.count + self.zero_count {
            0.0
        } else {
            let pos_rank = rank - self.neg_store.count - self.zero_count;
            let k = self.pos_store.key_at_rank(pos_rank);
            self.mapping.value(k)
        }
    }
}
