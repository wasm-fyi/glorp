use crate::bwt::FmTextBwt;
use crate::fmd_index::BiInterval;

#[derive(Clone, Copy, Debug)]
pub struct Smem {
    pub q_start: u16,
    pub q_end: u16,
    pub interval: BiInterval,
}

/// Heng Li's BWA-MEM SMEM (Super-Maximal Exact Match) finder at pivot `x`:
/// returns `(next_x, count)` and pushes discovered SMEMs covering `x` into `out`.
pub fn smem_at_pivot(
    fmd: &FmTextBwt,
    query: &[u8],
    x: usize,
    min_occ: u32,
    min_len: usize,
    curr: &mut Vec<(usize, BiInterval)>,
    prev: &mut Vec<(usize, BiInterval)>,
    out: &mut Vec<Smem>,
) -> usize {
    let qlen = query.len();
    if x >= qlen || query[x] >= 4 {
        return x + 1;
    }

    curr.clear();
    prev.clear();

    let mut ik = fmd.init_interval(query[x]);
    if ik.size == 0 {
        return x + 1;
    }

    // 1. Forward extension pass from pivot `x`
    let mut i = x + 1;
    while i < qlen {
        let a = query[i];
        if a >= 4 {
            curr.push((i, ik));
            break;
        }
        let next_ik = fmd.forward_ext(ik, a);
        if next_ik.size != ik.size {
            curr.push((i, ik));
            if next_ik.size < min_occ {
                break;
            }
        }
        ik = next_ik;
        i += 1;
    }
    if i == qlen && ik.size >= min_occ {
        curr.push((qlen, ik));
    }
    if curr.is_empty() {
        return x + 1;
    }

    // Reverse `curr` so longest right-extensions come first for backward sweep
    curr.reverse();
    let ret_x = curr[0].0;

    // 2. Backward extension pass from `x - 1` down to `0`
    let mut j = x as isize - 1;
    while j >= 0 {
        let a = query[j as usize];
        prev.clear();
        let mut prev_size = 0u32;

        for &(end_pos, intv) in curr.iter() {
            let next_ik = if a < 4 {
                fmd.backward_ext(intv, a)
            } else {
                BiInterval { k: 0, l: 0, size: 0 }
            };
            if next_ik.size < min_occ {
                // Cannot extend further left: emit if strictly maximal on the right
                if prev.is_empty() && (end_pos - (j as usize + 1)) >= min_len {
                    out.push(Smem {
                        q_start: (j + 1) as u16,
                        q_end: end_pos as u16,
                        interval: intv,
                    });
                }
            } else if prev.is_empty() || next_ik.size != prev_size {
                prev.push((end_pos, next_ik));
                prev_size = next_ik.size;
            }
        }

        core::mem::swap(curr, prev);
        if curr.is_empty() {
            break;
        }
        j -= 1;
    }

    // Emit any surviving longest interval that reached query position 0
    if !curr.is_empty() {
        let (end_pos, intv) = curr[0];
        if end_pos >= min_len {
            out.push(Smem {
                q_start: 0,
                q_end: end_pos as u16,
                interval: intv,
            });
        }
    }

    ret_x
}

/// Collects all SMEMs across a read plus BWA-MEM pass-2 re-seeding for long low-copy SMEMs.
pub fn collect_read_smems(
    fmd: &FmTextBwt,
    query: &[u8],
    min_seed_len: usize,
    reseed_factor: usize,
    max_intv: u32,
) -> Vec<Smem> {
    let mut smems = Vec::new();
    let mut curr = Vec::with_capacity(32);
    let mut prev = Vec::with_capacity(32);

    // Pass 1: primary SMEM sweep
    let mut x = 0usize;
    while x < query.len() {
        x = smem_at_pivot(fmd, query, x, 1, min_seed_len, &mut curr, &mut prev, &mut smems);
    }

    // Pass 2: BWA-MEM re-seeding on long SMEMs with <= max_intv hits
    let pass1_len = smems.len();
    let reseed_len = (min_seed_len * reseed_factor) / 2;
    for idx in 0..pass1_len {
        let s = smems[idx];
        let slen = (s.q_end - s.q_start) as usize;
        if slen >= reseed_len && s.interval.size <= max_intv {
            let mid = ((s.q_start as usize) + (s.q_end as usize)) / 2;
            let _ = smem_at_pivot(
                fmd,
                query,
                mid,
                s.interval.size + 1,
                min_seed_len,
                &mut curr,
                &mut prev,
                &mut smems,
            );
        }
    }

    // Sort SMEMs deterministically by (q_start, q_end, k)
    smems.sort_unstable_by(|a, b| {
        a.q_start
            .cmp(&b.q_start)
            .then_with(|| a.q_end.cmp(&b.q_end))
            .then_with(|| a.interval.k.cmp(&b.interval.k))
    });
    smems
}
