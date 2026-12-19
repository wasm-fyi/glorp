//! Sublinear-space r-index (Gagie-Navarro-Prezza 2020) + MONI LCP thresholds
//! (Bannai-Gagie-I 2020) built from RLE-BWT, Suffix Array, and LCP array.

use crate::pangenome::ALPHABET_SIZE;

pub const SA_NONE: u32 = u32::MAX;

pub struct RIndexTables {
    pub n: u32,
    pub num_runs: u32,
    pub c_array: [u32; ALPHABET_SIZE],
    pub run_char: Vec<u8>,
    pub run_start: Vec<u32>,
    pub run_len: Vec<u32>,
    pub run_char_rank: Vec<u32>,
    pub sa_start: Vec<u32>,
    pub sa_end: Vec<u32>,
    pub threshold: Vec<u32>,
    pub char_runs_off: [u32; ALPHABET_SIZE + 1],
    pub char_runs: Vec<u32>,
    /// Sorted by `phi_keys` (SA_end[j]); `phi_vals` holds SA[run_end[j] + 1].
    pub phi_keys: Vec<u32>,
    pub phi_vals: Vec<u32>,
}

impl RIndexTables {
    pub fn build(sa: &[u32], lcp: &[u32], bwt: &[u8]) -> Self {
        let n = bwt.len();
        debug_assert_eq!(sa.len(), n);
        debug_assert_eq!(lcp.len(), n);

        // 1. Character counts and C-array
        let mut counts = [0u32; ALPHABET_SIZE];
        for &c in bwt {
            counts[c as usize] += 1;
        }
        let mut c_array = [0u32; ALPHABET_SIZE];
        let mut acc = 0u32;
        for sym in 0..ALPHABET_SIZE {
            c_array[sym] = acc;
            acc += counts[sym];
        }

        // 2. Run-length encode BWT and sample SA strictly at run boundaries
        let mut run_char = Vec::new();
        let mut run_start = Vec::new();
        let mut run_len = Vec::new();
        let mut run_char_rank = Vec::new();
        let mut sa_start = Vec::new();
        let mut sa_end = Vec::new();

        let mut seen = [0u32; ALPHABET_SIZE];
        let mut i = 0usize;
        while i < n {
            let ch = bwt[i];
            let start = i;
            while i < n && bwt[i] == ch {
                i += 1;
            }
            let len = (i - start) as u32;
            let end = i - 1;

            run_char.push(ch);
            run_start.push(start as u32);
            run_len.push(len);
            run_char_rank.push(seen[ch as usize]);
            sa_start.push(sa[start]);
            sa_end.push(sa[end]);

            seen[ch as usize] += len;
        }

        let r = run_char.len();

        // 3. Group run indices by character for O(log r_c) rank and predecessor queries
        let mut char_run_counts = [0u32; ALPHABET_SIZE];
        for &ch in &run_char {
            char_run_counts[ch as usize] += 1;
        }
        let mut char_runs_off = [0u32; ALPHABET_SIZE + 1];
        for sym in 0..ALPHABET_SIZE {
            char_runs_off[sym + 1] = char_runs_off[sym] + char_run_counts[sym];
        }
        let mut char_runs = vec![0u32; r];
        let mut write_ptr = [0usize; ALPHABET_SIZE];
        for sym in 0..ALPHABET_SIZE {
            write_ptr[sym] = char_runs_off[sym] as usize;
        }
        for (j, &ch) in run_char.iter().enumerate() {
            let s = ch as usize;
            char_runs[write_ptr[s]] = j as u32;
            write_ptr[s] += 1;
        }

        // 4. Compute Bannai-Gagie-I MONI thresholds:
        // For each consecutive pair of runs (j1, j2) with the same character c,
        // threshold[j2] = argmin_{k in (run_end[j1], run_start[j2]]} lcp[k].
        let mut threshold = vec![0u32; r];
        for sym in 0..ALPHABET_SIZE {
            let lo = char_runs_off[sym] as usize;
            let hi = char_runs_off[sym + 1] as usize;
            if hi <= lo + 1 {
                continue;
            }
            for idx in (lo + 1)..hi {
                let j1 = char_runs[idx - 1] as usize;
                let j2 = char_runs[idx] as usize;
                let e1 = (run_start[j1] + run_len[j1] - 1) as usize;
                let s2 = run_start[j2] as usize;

                let mut min_lcp = u32::MAX;
                let mut min_pos = s2 as u32;
                for k in (e1 + 1)..=s2 {
                    if lcp[k] < min_lcp {
                        min_lcp = lcp[k];
                        min_pos = k as u32;
                    }
                }
                threshold[j2] = min_pos;
            }
        }

        // 5. Build sorted Phi^{-1} sparse predecessor table:
        // Key = SA[run_end[j]], Value = SA[run_end[j] + 1] (or SA_NONE if run_end[j] == n - 1).
        let mut phi_pairs: Vec<(u32, u32)> = Vec::with_capacity(r);
        for j in 0..r {
            let end_idx = (run_start[j] + run_len[j] - 1) as usize;
            let key = sa[end_idx];
            let val = if end_idx + 1 < n {
                sa[end_idx + 1]
            } else {
                SA_NONE
            };
            phi_pairs.push((key, val));
        }
        phi_pairs.sort_unstable_by_key(|&(k, _)| k);

        let mut phi_keys = Vec::with_capacity(r);
        let mut phi_vals = Vec::with_capacity(r);
        for (k, v) in phi_pairs {
            phi_keys.push(k);
            phi_vals.push(v);
        }

        Self {
            n: n as u32,
            num_runs: r as u32,
            c_array,
            run_char,
            run_start,
            run_len,
            run_char_rank,
            sa_start,
            sa_end,
            threshold,
            char_runs_off,
            char_runs,
            phi_keys,
            phi_vals,
        }
    }
}
