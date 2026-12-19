use crate::mbr::{Mbr16, DIM};

pub const MAX_OVERLAP_RATIO: f64 = 0.18;

#[derive(Clone, Copy)]
pub struct SplitCandidate {
    pub dim: usize,
    pub split_idx: usize,
    pub overlap: f64,
    pub union_vol: f64,
    pub margin: f32,
}

pub enum SplitDecision {
    UseSplit {
        dim: usize,
        left_indices: Vec<usize>,
        right_indices: Vec<usize>,
        topological: bool,
    },
    ExpandSupernode,
}

fn eval_axis_split(
    mbrs: &[Mbr16],
    order: &[usize],
    min_fill: usize,
    dim: usize,
) -> Option<SplitCandidate> {
    let n = order.len();
    if n < 2 * min_fill {
        return None;
    }

    let mut prefix_mbr = vec![Mbr16::empty(); n];
    let mut suffix_mbr = vec![Mbr16::empty(); n];

    prefix_mbr[0] = mbrs[order[0]];
    for i in 1..n {
        prefix_mbr[i] = prefix_mbr[i - 1].union(&mbrs[order[i]]);
    }
    suffix_mbr[n - 1] = mbrs[order[n - 1]];
    for i in (0..n - 1).rev() {
        suffix_mbr[i] = suffix_mbr[i + 1].union(&mbrs[order[i]]);
    }

    let mut best: Option<SplitCandidate> = None;
    for k in min_fill..=(n - min_fill) {
        let left = &prefix_mbr[k - 1];
        let right = &suffix_mbr[k];
        let ov = left.overlap_volume(right);
        let uvol = left.volume() + right.volume();
        let marg = left.margin() + right.margin();
        let cand = SplitCandidate {
            dim,
            split_idx: k,
            overlap: ov,
            union_vol: uvol,
            margin: marg,
        };
        best = match best {
            None => Some(cand),
            Some(b) => {
                if cand.overlap < b.overlap - 1e-12
                    || ((cand.overlap - b.overlap).abs() <= 1e-12
                        && (cand.union_vol < b.union_vol - 1e-12
                            || ((cand.union_vol - b.union_vol).abs() <= 1e-12 && cand.margin < b.margin)))
                {
                    Some(cand)
                } else {
                    Some(b)
                }
            }
        };
    }
    best
}

/// Berchtold X-Tree Split Algorithm:
/// 1. Topological split: inspect dimensions from common split-history bitmask to find overlap-free split.
/// 2. Overlap-minimal split: evaluate all 16 dimensions (sorted by lo and hi).
/// 3. If overlap / volume > MAX_OVERLAP_RATIO and supernode expansion is allowed, enlarge into Supernode!
pub fn decide_xtree_split(
    mbrs: &[Mbr16],
    split_masks: Option<&[u32]>,
    min_fill: usize,
    can_supernode: bool,
) -> SplitDecision {
    let n = mbrs.len();
    let mut order: Vec<usize> = (0..n).collect();

    // 1. Topological split attempt on common split history dimensions
    if let Some(masks) = split_masks {
        let mut common_mask = !0u32;
        for &m in masks {
            common_mask &= m;
        }
        if common_mask != 0 {
            for d in 0..DIM {
                if ((common_mask >> d) & 1) != 0 {
                    order.sort_by(|&a, &b| {
                        mbrs[a].hi[d]
                            .total_cmp(&mbrs[b].hi[d])
                            .then_with(|| mbrs[a].lo[d].total_cmp(&mbrs[b].lo[d]))
                    });
                    if let Some(cand) = eval_axis_split(mbrs, &order, min_fill, d) {
                        if cand.overlap <= 1e-9 {
                            let left = order[..cand.split_idx].to_vec();
                            let right = order[cand.split_idx..].to_vec();
                            return SplitDecision::UseSplit {
                                dim: d,
                                left_indices: left,
                                right_indices: right,
                                topological: true,
                            };
                        }
                    }
                }
            }
        }
    }

    // 2. Overlap-minimal split across all dimensions (R*-tree / X-Tree overlap scan)
    let mut best_cand: Option<SplitCandidate> = None;
    let mut best_order: Vec<usize> = Vec::new();
    let mut best_margin_sum = vec![0.0f32; DIM];

    for d in 0..DIM {
        for by_hi in [false, true] {
            order.sort_by(|&a, &b| {
                let ka = if by_hi { mbrs[a].hi[d] } else { mbrs[a].lo[d] };
                let kb = if by_hi { mbrs[b].hi[d] } else { mbrs[b].lo[d] };
                ka.total_cmp(&kb).then_with(|| a.cmp(&b))
            });
            if let Some(cand) = eval_axis_split(mbrs, &order, min_fill, d) {
                best_margin_sum[d] += cand.margin;
                let better = match best_cand {
                    None => true,
                    Some(b) => {
                        cand.overlap < b.overlap - 1e-12
                            || ((cand.overlap - b.overlap).abs() <= 1e-12
                                && (cand.union_vol < b.union_vol - 1e-12
                                    || ((cand.union_vol - b.union_vol).abs() <= 1e-12
                                        && cand.margin < b.margin)))
                    }
                };
                if better {
                    best_cand = Some(cand);
                    best_order = order.clone();
                }
            }
        }
    }

    if let Some(best) = best_cand {
        let ratio = if best.union_vol > 1e-18 {
            best.overlap / best.union_vol
        } else {
            0.0
        };
        if can_supernode && ratio > MAX_OVERLAP_RATIO {
            return SplitDecision::ExpandSupernode;
        }
        let left = best_order[..best.split_idx].to_vec();
        let right = best_order[best.split_idx..].to_vec();
        SplitDecision::UseSplit {
            dim: best.dim,
            left_indices: left,
            right_indices: right,
            topological: false,
        }
    } else {
        SplitDecision::ExpandSupernode
    }
}
