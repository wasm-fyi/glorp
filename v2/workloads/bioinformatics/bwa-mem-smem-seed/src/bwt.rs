use crate::simd_utils::simd_count_eq_64;

pub const BASE_SENTINEL: u8 = 4;
pub const SA_SAMPLE_RATE: usize = 8;
pub const OCC_BLOCK: usize = 64;

#[derive(Clone)]
pub struct FmTextBwt {
    pub total_len: usize,
    pub ref_len: usize,
    pub bwt: Vec<u8>,
    pub c_table: [u32; 6],
    pub occ_checkpoints: Vec<[u32; 4]>,
    pub sa_samples: Vec<u32>,
    pub sentinel_pos: u32,
}

/// Builds the bidirectional DNA text `ref + rc(ref) + '$'` and constructs its
/// suffix array (prefix doubling with counting sort), BWT, C-table, and sampled SA/OCC.
pub fn build_fmd_bwt(reference: &[u8]) -> FmTextBwt {
    let ref_len = reference.len();
    let total_len = ref_len * 2 + 1;

    let mut text = Vec::with_capacity(total_len);
    text.extend_from_slice(reference);
    for &b in reference.iter().rev() {
        text.push(if b < 4 { 3 - b } else { b });
    }
    text.push(BASE_SENTINEL);

    // Prefix-doubling Suffix Array construction O(N log N)
    let mut sa: Vec<u32> = (0..total_len as u32).collect();
    let mut rk: Vec<i32> = text.iter().map(|&b| b as i32).collect();
    let mut tmp_rk = vec![0i32; total_len];
    let mut tmp_sa = vec![0u32; total_len];

    // Initial counting sort by 1st character
    let mut cnt = vec![0usize; total_len.max(8)];
    for &r in &rk {
        cnt[r as usize] += 1;
    }
    for i in 1..6 {
        cnt[i] += cnt[i - 1];
    }
    for &idx in sa.iter().rev() {
        let r = rk[idx as usize] as usize;
        cnt[r] -= 1;
        tmp_sa[cnt[r]] = idx;
    }
    sa.copy_from_slice(&tmp_sa);

    let mut k = 1usize;
    let mut max_rank = 5usize;
    while k < total_len {
        // Sort by second key (sa[i] + k)
        let mut p = 0usize;
        for i in (total_len - k)..total_len {
            tmp_sa[p] = i as u32;
            p += 1;
        }
        for &s in &sa {
            let su = s as usize;
            if su >= k {
                tmp_sa[p] = (su - k) as u32;
                p += 1;
            }
        }

        // Counting sort by first key
        let buckets = max_rank + 1;
        for c in &mut cnt[..buckets] {
            *c = 0;
        }
        for &s in &tmp_sa {
            cnt[rk[s as usize] as usize] += 1;
        }
        for i in 1..buckets {
            cnt[i] += cnt[i - 1];
        }
        for &s in tmp_sa.iter().rev() {
            let r = rk[s as usize] as usize;
            cnt[r] -= 1;
            sa[cnt[r]] = s;
        }

        // Recompute ranks
        tmp_rk[sa[0] as usize] = 0;
        let mut classes = 1usize;
        for i in 1..total_len {
            let a = sa[i - 1] as usize;
            let b = sa[i] as usize;
            let a2 = if a + k < total_len { rk[a + k] } else { -1 };
            let b2 = if b + k < total_len { rk[b + k] } else { -1 };
            if rk[a] != rk[b] || a2 != b2 {
                classes += 1;
            }
            tmp_rk[b] = (classes - 1) as i32;
        }
        rk.copy_from_slice(&tmp_rk);
        max_rank = classes;
        if classes == total_len {
            break;
        }
        k <<= 1;
    }

    // Build BWT, C-table, and sampled SA
    let mut bwt = vec![0u8; total_len];
    let mut c_table = [0u32; 6];
    let sa_samples_len = (total_len + SA_SAMPLE_RATE - 1) / SA_SAMPLE_RATE;
    let mut sa_samples = vec![0u32; sa_samples_len];
    let mut sentinel_pos = 0u32;

    // Count symbol frequencies: '$'(4) comes first lexicographically in BWA-MEM FMD-index!
    // Wait: let's map '$' to rank 0 in C-table or keep '$' as rank 4?
    // Notice in our SA sort above, A=0 < C=1 < G=2 < T=3 < $=4, so '$' is at the END of SA!
    // That works cleanly as long as C-table matches the SA order: C[0]=0, C[1]=cnt(A), ... C[4]=cnt(A..T).
    let mut counts = [0u32; 5];
    for &b in &text {
        counts[b as usize] += 1;
    }
    let mut acc = 0u32;
    for i in 0..5 {
        c_table[i] = acc;
        acc += counts[i];
    }
    c_table[5] = acc;

    for (i, &pos) in sa.iter().enumerate() {
        let p = pos as usize;
        let ch = if p == 0 {
            text[total_len - 1]
        } else {
            text[p - 1]
        };
        bwt[i] = ch;
        if ch == BASE_SENTINEL {
            sentinel_pos = i as u32;
        }
        if (i % SA_SAMPLE_RATE) == 0 {
            sa_samples[i / SA_SAMPLE_RATE] = pos;
        }
    }

    // Build OCC checkpoints every OCC_BLOCK (64) positions
    let num_cp = (total_len / OCC_BLOCK) + 1;
    let mut occ_checkpoints = Vec::with_capacity(num_cp);
    let mut running = [0u32; 4];
    for idx in 0..total_len {
        if (idx % OCC_BLOCK) == 0 {
            occ_checkpoints.push(running);
        }
        let b = bwt[idx];
        if b < 4 {
            running[b as usize] += 1;
        }
    }
    if (total_len % OCC_BLOCK) == 0 {
        occ_checkpoints.push(running);
    }

    FmTextBwt {
        total_len,
        ref_len,
        bwt,
        c_table,
        occ_checkpoints,
        sa_samples,
        sentinel_pos,
    }
}

impl FmTextBwt {
    /// Returns number of occurrences of base `c` (0..4) in `bwt[0..pos]`.
    #[inline]
    pub fn occ(&self, pos: u32, c: u8) -> u32 {
        let p = pos as usize;
        let cp_idx = p / OCC_BLOCK;
        let base_count = self.occ_checkpoints[cp_idx][c as usize];
        let start = cp_idx * OCC_BLOCK;
        if p > start {
            base_count + simd_count_eq_64(&self.bwt[start..p], c)
        } else {
            base_count
        }
    }

    /// Resolves `SA[idx]` using sampled SA and LF-mapping steps.
    pub fn resolve_sa(&self, mut idx: u32) -> u32 {
        let mut steps = 0u32;
        while (idx as usize % SA_SAMPLE_RATE) != 0 {
            let b = self.bwt[idx as usize];
            if b == BASE_SENTINEL {
                return steps;
            }
            idx = self.c_table[b as usize] + self.occ(idx, b);
            steps += 1;
        }
        let sampled = self.sa_samples[idx as usize / SA_SAMPLE_RATE];
        ((sampled as usize + steps as usize) % self.total_len) as u32
    }
}
