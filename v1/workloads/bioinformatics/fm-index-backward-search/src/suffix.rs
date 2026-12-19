use alloc::vec;
use alloc::vec::Vec;

/// Builds the cyclic suffix array of `text` (terminated by unique sentinel `$` < `A` < `C` < `G` < `T`)
/// in O(n log n) time via prefix-doubling with counting sort.
pub fn build_suffix_array(text: &[u8]) -> Vec<u32> {
    let n = text.len();
    if n == 0 {
        return Vec::new();
    }
    if n == 1 {
        return vec![0];
    }

    let alpha = 256usize;
    let cnt_len = n.max(alpha);
    let mut sa = vec![0u32; n];
    let mut rank = vec![0u32; n];
    let mut tmp_sa = vec![0u32; n];
    let mut tmp_rank = vec![0u32; n];
    let mut cnt = vec![0u32; cnt_len];

    // Step 0: counting sort single bytes
    for &b in text {
        cnt[b as usize] += 1;
    }
    for i in 1..alpha {
        cnt[i] += cnt[i - 1];
    }
    for i in (0..n).rev() {
        let b = text[i] as usize;
        cnt[b] -= 1;
        sa[cnt[b] as usize] = i as u32;
    }

    rank[sa[0] as usize] = 0;
    let mut classes = 1u32;
    for i in 1..n {
        if text[sa[i] as usize] != text[sa[i - 1] as usize] {
            classes += 1;
        }
        rank[sa[i] as usize] = classes - 1;
    }

    // Prefix doubling
    let mut h = 1usize;
    while h < n && (classes as usize) < n {
        for i in 0..n {
            let p = sa[i] as usize;
            tmp_sa[i] = if p >= h { (p - h) as u32 } else { (n + p - h) as u32 };
        }

        for c in cnt[..classes as usize].iter_mut() {
            *c = 0;
        }
        for i in 0..n {
            cnt[rank[tmp_sa[i] as usize] as usize] += 1;
        }
        for i in 1..classes as usize {
            cnt[i] += cnt[i - 1];
        }
        for i in (0..n).rev() {
            let pos = tmp_sa[i] as usize;
            let r = rank[pos] as usize;
            cnt[r] -= 1;
            sa[cnt[r] as usize] = pos as u32;
        }

        tmp_rank[sa[0] as usize] = 0;
        let mut next_classes = 1u32;
        for i in 1..n {
            let cur = sa[i] as usize;
            let prev = sa[i - 1] as usize;
            let cur2 = (cur + h) % n;
            let prev2 = (prev + h) % n;
            if rank[cur] != rank[prev] || rank[cur2] != rank[prev2] {
                next_classes += 1;
            }
            tmp_rank[cur] = next_classes - 1;
        }
        rank.copy_from_slice(&tmp_rank);
        classes = next_classes;
        h <<= 1;
    }

    sa
}
