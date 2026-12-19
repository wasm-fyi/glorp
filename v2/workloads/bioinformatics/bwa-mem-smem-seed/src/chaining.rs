use crate::bwt::FmTextBwt;
use crate::simd_utils::simd_max4_i32;
use crate::smem::Smem;

#[derive(Clone, Copy, Debug)]
pub struct SeedHit {
    pub q_beg: u16,
    pub q_end: u16,
    pub r_beg: u32,
    pub is_rev: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct SeedChain {
    pub q_beg: u16,
    pub q_end: u16,
    pub r_beg: u32,
    pub r_end: u32,
    pub is_rev: bool,
    pub weight: i32,
    pub num_seeds: u16,
    pub mapq_est: u8,
}

const MAX_OCC_PER_SMEM: u32 = 24;
const MAX_CHAIN_GAP: i32 = 120;

/// Expands SMEM intervals to genomic seed hits, performs collinear DP chaining,
/// and filters repetitive / shadowed chains using BWA-MEM chain weighting.
pub fn chain_and_filter_seeds(fmd: &FmTextBwt, smems: &[Smem], ref_len: usize) -> Vec<SeedChain> {
    let mut hits: Vec<SeedHit> = Vec::with_capacity(smems.len() * 2);

    for s in smems {
        let len = (s.q_end - s.q_start) as usize;
        // Skip ultra-repetitive SMEMs (BWA-MEM maxOcc filter)
        let occ = s.interval.size.min(MAX_OCC_PER_SMEM);
        if s.interval.size > MAX_OCC_PER_SMEM * 4 {
            continue;
        }
        for o in 0..occ {
            let sa_pos = fmd.resolve_sa(s.interval.k + o) as usize;
            if sa_pos < ref_len {
                hits.push(SeedHit {
                    q_beg: s.q_start,
                    q_end: s.q_end,
                    r_beg: sa_pos as u32,
                    is_rev: false,
                });
            } else if sa_pos < ref_len * 2 {
                // Convert RC coordinate back to forward reference coordinate
                let rc_end = sa_pos - ref_len + len;
                if rc_end <= ref_len {
                    hits.push(SeedHit {
                        q_beg: s.q_start,
                        q_end: s.q_end,
                        r_beg: (ref_len - rc_end) as u32,
                        is_rev: true,
                    });
                }
            }
        }
    }

    if hits.is_empty() {
        return Vec::new();
    }

    hits.sort_unstable_by(|a, b| {
        a.is_rev
            .cmp(&b.is_rev)
            .then_with(|| a.r_beg.cmp(&b.r_beg))
            .then_with(|| a.q_beg.cmp(&b.q_beg))
    });

    let n = hits.len();
    let mut dp_score = vec![0i32; n];
    let mut parent = vec![-1i32; n];

    for i in 0..n {
        let hi = hits[i];
        let seed_len_i = (hi.q_end - hi.q_beg) as i32;
        let mut best = seed_len_i * 2;
        let mut best_p = -1i32;

        // Banded predecessor search up to 16 preceding hits on same strand
        let start_j = i.saturating_sub(16);
        let mut cand_scores = [i32::MIN; 4];
        let mut cand_idx = [0usize; 4];
        let mut cand_cnt = 0usize;

        for j in (start_j..i).rev() {
            let hj = hits[j];
            if hj.is_rev != hi.is_rev {
                break;
            }
            let dr = hi.r_beg as i32 - hj.r_beg as i32;
            let dq = hi.q_beg as i32 - hj.q_beg as i32;
            if dr <= 0 || dq <= 0 || dr > MAX_CHAIN_GAP || dq > MAX_CHAIN_GAP {
                continue;
            }
            let ov_q = (hj.q_end as i32 - hi.q_beg as i32).max(0);
            let gain = (seed_len_i - ov_q).max(0) * 2;
            let gap_diff = (dr - dq).abs();
            let gap_pen = if gap_diff == 0 {
                0
            } else {
                2 + gap_diff
            };
            let sc = dp_score[j] + gain - gap_pen;
            if cand_cnt < 4 {
                cand_scores[cand_cnt] = sc;
                cand_idx[cand_cnt] = j;
                cand_cnt += 1;
            }
            if sc > best {
                best = sc;
                best_p = j as i32;
            }
        }
        if cand_cnt == 4 {
            let max4 = simd_max4_i32(cand_scores);
            if max4 > best {
                best = max4;
                for k in 0..4 {
                    if cand_scores[k] == max4 {
                        best_p = cand_idx[k] as i32;
                        break;
                    }
                }
            }
        }

        dp_score[i] = best;
        parent[i] = best_p;
    }

    // Backtrack non-overlapping chains greedily from highest DP score
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_unstable_by(|&a, &b| dp_score[b].cmp(&dp_score[a]).then_with(|| a.cmp(&b)));

    let mut used = vec![false; n];
    let mut chains = Vec::new();

    for &end_idx in &order {
        if used[end_idx] {
            continue;
        }
        let mut cur = end_idx as i32;
        let mut q_min = u16::MAX;
        let mut q_max = 0u16;
        let mut r_min = u32::MAX;
        let mut r_max = 0u32;
        let mut count = 0u16;
        let mut conflict = false;

        while cur >= 0 {
            let u = cur as usize;
            if used[u] {
                conflict = true;
                break;
            }
            used[u] = true;
            let h = hits[u];
            q_min = q_min.min(h.q_beg);
            q_max = q_max.max(h.q_end);
            r_min = r_min.min(h.r_beg);
            r_max = r_max.max(h.r_beg + (h.q_end - h.q_beg) as u32);
            count += 1;
            cur = parent[u];
        }

        if !conflict && count > 0 {
            let w = dp_score[end_idx];
            if w >= 28 {
                chains.push(SeedChain {
                    q_beg: q_min,
                    q_end: q_max,
                    r_beg: r_min,
                    r_end: r_max,
                    is_rev: hits[end_idx].is_rev,
                    weight: w,
                    num_seeds: count,
                    mapq_est: 60,
                });
            }
        }
    }

    // Estimate MAPQ and filter repetitive chains using top-vs-second weight ratio
    chains.sort_unstable_by(|a, b| b.weight.cmp(&a.weight).then_with(|| a.r_beg.cmp(&b.r_beg)));
    if !chains.is_empty() {
        let best_w = chains[0].weight;
        let sec_w = if chains.len() > 1 { chains[1].weight } else { 0 };
        let diff = (best_w - sec_w).max(0) as f64;
        let raw_mapq = libm::round(6.02 * diff / 4.0).clamp(0.0, 60.0) as u8;
        chains[0].mapq_est = raw_mapq;
        for c in chains.iter_mut().skip(1) {
            c.mapq_est = 0;
        }
        // Keep primary + top secondary chains above 50% of best weight
        chains.retain(|c| c.weight * 2 >= best_w);
    }

    chains
}
