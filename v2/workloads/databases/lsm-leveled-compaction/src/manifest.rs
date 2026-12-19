use crate::sst::{simd_cmp_key16, Key16, SstFile};
use core::cmp::Ordering;

pub const NUM_LEVELS: usize = 5;
pub const L0_COMPACTION_TRIGGER: usize = 4;
pub const TARGET_SST_RAW_BYTES: usize = 3072;
pub const MAX_GRANDPARENT_OVERLAP_BYTES: usize = 12288;

pub struct CompactionJob {
    pub level: usize,
    pub target_level: usize,
    pub input_l: Vec<usize>,      // indices in levels[level]
    pub input_next: Vec<usize>,   // indices in levels[target_level]
    pub grandparent_bounds: Vec<Key16>,
    pub trivial_move: bool,
}

pub struct VersionSet {
    pub levels: [Vec<SstFile>; NUM_LEVELS],
    pub next_file_id: u64,
    pub next_seq: u64,
    pub compactions_run: u64,
    pub trivial_moves: u64,
    pub bytes_read: u64,
    pub bytes_written: u64,
    pub tombstones_dropped: u64,
}

impl VersionSet {
    pub fn new() -> Self {
        Self {
            levels: [Vec::new(), Vec::new(), Vec::new(), Vec::new(), Vec::new()],
            next_file_id: 1,
            next_seq: 1,
            compactions_run: 0,
            trivial_moves: 0,
            bytes_read: 0,
            bytes_written: 0,
            tombstones_dropped: 0,
        }
    }

    pub fn alloc_file_id(&mut self) -> u64 {
        let id = self.next_file_id;
        self.next_file_id += 1;
        id
    }

    pub fn level_bytes(&self, level: usize) -> usize {
        self.levels[level].iter().map(|f| f.raw_bytes).sum()
    }

    pub fn max_bytes_for_level(level: usize) -> usize {
        match level {
            0 => L0_COMPACTION_TRIGGER * TARGET_SST_RAW_BYTES,
            1 => 10 * 1024,
            2 => 40 * 1024,
            3 => 160 * 1024,
            _ => 640 * 1024,
        }
    }

    pub fn compaction_score(&self, level: usize) -> f64 {
        if level == 0 {
            let count_score = self.levels[0].len() as f64 / L0_COMPACTION_TRIGGER as f64;
            let byte_score =
                self.level_bytes(0) as f64 / Self::max_bytes_for_level(0) as f64;
            count_score.max(byte_score)
        } else {
            self.level_bytes(level) as f64 / Self::max_bytes_for_level(level) as f64
        }
    }

    pub fn pick_compaction(&self) -> Option<CompactionJob> {
        let mut best_level = None;
        let mut best_score = 1.0f64;
        for lvl in 0..(NUM_LEVELS - 1) {
            if self.levels[lvl].is_empty() {
                continue;
            }
            let s = self.compaction_score(lvl);
            if s >= best_score {
                best_score = s;
                best_level = Some(lvl);
            }
        }
        let level = best_level?;
        let target_level = level + 1;

        let mut input_l = Vec::new();
        if level == 0 {
            // Pick oldest L0 file and transitively include all overlapping L0 files
            input_l.push(0);
            let mut min_k = self.levels[0][0].min_key;
            let mut max_k = self.levels[0][0].max_key;
            loop {
                let mut added = false;
                for (i, f) in self.levels[0].iter().enumerate() {
                    if !input_l.contains(&i) && f.overlaps(&min_k, &max_k) {
                        if simd_cmp_key16(&f.min_key, &min_k) == Ordering::Less {
                            min_k = f.min_key;
                        }
                        if simd_cmp_key16(&f.max_key, &max_k) == Ordering::Greater {
                            max_k = f.max_key;
                        }
                        input_l.push(i);
                        added = true;
                    }
                }
                if !added {
                    break;
                }
            }
        } else {
            // Pick file in L_i with highest compensated score (raw_bytes + 32 * tombstones)
            let mut best_idx = 0usize;
            let mut best_weight = 0usize;
            for (i, f) in self.levels[level].iter().enumerate() {
                let w = f.raw_bytes + f.num_tombstones * 64;
                if w > best_weight {
                    best_weight = w;
                    best_idx = i;
                }
            }
            input_l.push(best_idx);
        }

        // Compute aggregate [min_key, max_key] of input_l
        let mut min_k = self.levels[level][input_l[0]].min_key;
        let mut max_k = self.levels[level][input_l[0]].max_key;
        for &idx in &input_l[1..] {
            let f = &self.levels[level][idx];
            if simd_cmp_key16(&f.min_key, &min_k) == Ordering::Less {
                min_k = f.min_key;
            }
            if simd_cmp_key16(&f.max_key, &max_k) == Ordering::Greater {
                max_k = f.max_key;
            }
        }

        // Find overlapping files in target_level
        let mut input_next = Vec::new();
        for (i, f) in self.levels[target_level].iter().enumerate() {
            if f.overlaps(&min_k, &max_k) {
                input_next.push(i);
            }
        }

        // Expand range to include input_next, then check if any additional files in L_level
        // fall strictly inside the expanded boundary (RocksDB SetupOtherInputs optimization)
        if !input_next.is_empty() && level > 0 {
            let mut exp_min = min_k;
            let mut exp_max = max_k;
            for &idx in &input_next {
                let f = &self.levels[target_level][idx];
                if simd_cmp_key16(&f.min_key, &exp_min) == Ordering::Less {
                    exp_min = f.min_key;
                }
                if simd_cmp_key16(&f.max_key, &exp_max) == Ordering::Greater {
                    exp_max = f.max_key;
                }
            }
            // Collect grandparent cut points in L_{target_level + 1}
            let _ = (exp_min, exp_max);
        }

        let mut grandparent_overlap_bytes = 0usize;
        let mut grandparent_bounds = Vec::new();
        if target_level + 1 < NUM_LEVELS {
            for f in &self.levels[target_level + 1] {
                if f.overlaps(&min_k, &max_k) {
                    grandparent_overlap_bytes += f.raw_bytes;
                    grandparent_bounds.push(f.max_key);
                }
            }
        }

        let trivial_move = level >= 1
            && input_l.len() == 1
            && input_next.is_empty()
            && grandparent_overlap_bytes <= MAX_GRANDPARENT_OVERLAP_BYTES;

        Some(CompactionJob {
            level,
            target_level,
            input_l,
            input_next,
            grandparent_bounds,
            trivial_move,
        })
    }

    pub fn is_bottommost_for_range(&self, target_level: usize, min_k: &Key16, max_k: &Key16) -> bool {
        for lvl in (target_level + 1)..NUM_LEVELS {
            for f in &self.levels[lvl] {
                if f.overlaps(min_k, max_k) {
                    return false;
                }
            }
        }
        true
    }
}
