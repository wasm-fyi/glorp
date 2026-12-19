//! Linear-time SA-IS Suffix Array construction (Nong, Zhang, Chan 2009),
//! Kasai's O(n) LCP array construction, and Burrows-Wheeler Transform.

use crate::pangenome::ALPHABET_SIZE;

fn build_buckets(s: &[u32], k: usize, end: bool) -> Vec<usize> {
    let mut bkt = vec![0usize; k];
    for &c in s {
        bkt[c as usize] += 1;
    }
    let mut sum = 0usize;
    if end {
        for slot in &mut bkt {
            sum += *slot;
            *slot = sum;
        }
    } else {
        for slot in &mut bkt {
            let cnt = *slot;
            *slot = sum;
            sum += cnt;
        }
    }
    bkt
}

fn induce_sort(s: &[u32], sa: &mut [i32], is_s: &[bool], k: usize) {
    let n = s.len();

    // Forward pass: induce L-type suffixes from sorted LMS / L suffixes
    let mut bkt = build_buckets(s, k, false);
    for i in 0..n {
        let p = sa[i];
        if p > 0 {
            let j = (p - 1) as usize;
            if !is_s[j] {
                let c = s[j] as usize;
                sa[bkt[c]] = j as i32;
                bkt[c] += 1;
            }
        }
    }

    // Backward pass: induce S-type suffixes from sorted L / S suffixes
    let mut bkt = build_buckets(s, k, true);
    for i in (0..n).rev() {
        let p = sa[i];
        if p > 0 {
            let j = (p - 1) as usize;
            if is_s[j] {
                let c = s[j] as usize;
                bkt[c] -= 1;
                sa[bkt[c]] = j as i32;
            }
        }
    }
}

#[inline]
fn is_lms(is_s: &[bool], i: usize) -> bool {
    i > 0 && is_s[i] && !is_s[i - 1]
}

fn lms_substrings_equal(s: &[u32], is_s: &[bool], mut a: usize, mut b: usize) -> bool {
    let n = s.len();
    loop {
        if a == n || b == n {
            return false;
        }
        if s[a] != s[b] || is_s[a] != is_s[b] {
            return false;
        }
        a += 1;
        b += 1;
        if a == n || b == n {
            return a == n && b == n;
        }
        let a_lms = is_lms(is_s, a);
        let b_lms = is_lms(is_s, b);
        if a_lms || b_lms {
            return a_lms && b_lms && s[a] == s[b];
        }
    }
}

fn sais_rec(s: &[u32], k: usize) -> Vec<u32> {
    let n = s.len();
    if n == 1 {
        return vec![0];
    }
    if n == 2 {
        return if s[0] < s[1] { vec![0, 1] } else { vec![1, 0] };
    }

    // Classify each suffix as S-type (true) or L-type (false)
    let mut is_s = vec![false; n];
    is_s[n - 1] = true; // sentinel is always S-type
    for i in (0..n - 1).rev() {
        if s[i] < s[i + 1] {
            is_s[i] = true;
        } else if s[i] > s[i + 1] {
            is_s[i] = false;
        } else {
            is_s[i] = is_s[i + 1];
        }
    }

    // Collect LMS positions and place them at bucket ends
    let mut sa = vec![-1i32; n];
    let mut bkt = build_buckets(s, k, true);
    for i in 1..n {
        if is_lms(&is_s, i) {
            let c = s[i] as usize;
            bkt[c] -= 1;
            sa[bkt[c]] = i as i32;
        }
    }

    // First induced sort to order LMS substrings
    induce_sort(s, &mut sa, &is_s, k);

    // Compact sorted LMS positions and assign lexicographic names
    let mut lms_names = vec![-1i32; n];
    let mut prev_lms: Option<usize> = None;
    let mut cur_name: i32 = -1;
    let mut has_dup = false;

    for &p in &sa {
        let idx = p as usize;
        if is_lms(&is_s, idx) {
            let same = match prev_lms {
                Some(prev) => lms_substrings_equal(s, &is_s, prev, idx),
                None => false,
            };
            if !same {
                cur_name += 1;
            } else {
                has_dup = true;
            }
            lms_names[idx] = cur_name;
            prev_lms = Some(idx);
        }
    }

    // Build reduced string s1 and original LMS position map
    let mut s1 = Vec::new();
    let mut lms_pos = Vec::new();
    for i in 1..n {
        if lms_names[i] >= 0 {
            s1.push(lms_names[i] as u32);
            lms_pos.push(i as i32);
        }
    }

    let sa1: Vec<u32> = if has_dup {
        sais_rec(&s1, (cur_name + 1) as usize)
    } else {
        let mut direct = vec![0u32; s1.len()];
        for (i, &name) in s1.iter().enumerate() {
            direct[name as usize] = i as u32;
        }
        direct
    };

    // Place LMS suffixes in exact sorted order at bucket ends, then final induced sort
    sa.fill(-1);
    let mut bkt = build_buckets(s, k, true);
    for &idx in sa1.iter().rev() {
        let p = lms_pos[idx as usize] as usize;
        let c = s[p] as usize;
        bkt[c] -= 1;
        sa[bkt[c]] = p as i32;
    }

    induce_sort(s, &mut sa, &is_s, k);

    sa.into_iter().map(|v| v as u32).collect()
}

/// Build the exact Suffix Array of `text` (must end with unique sentinel 0).
pub fn build_sa_is(text: &[u8]) -> Vec<u32> {
    let s: Vec<u32> = text.iter().map(|&b| b as u32).collect();
    sais_rec(&s, ALPHABET_SIZE)
}

/// Kasai's O(n) Longest Common Prefix array: `lcp[i] = LCP(SA[i-1], SA[i])`, `lcp[0] = 0`.
pub fn build_lcp(text: &[u8], sa: &[u32]) -> Vec<u32> {
    let n = text.len();
    let mut rank = vec![0u32; n];
    for (i, &pos) in sa.iter().enumerate() {
        rank[pos as usize] = i as u32;
    }
    let mut lcp = vec![0u32; n];
    let mut h = 0usize;
    for i in 0..n {
        let r = rank[i] as usize;
        if r > 0 {
            let j = sa[r - 1] as usize;
            while i + h < n && j + h < n && text[i + h] == text[j + h] {
                h += 1;
            }
            lcp[r] = h as u32;
            if h > 0 {
                h -= 1;
            }
        } else {
            h = 0;
        }
    }
    lcp
}

/// Construct the Burrows-Wheeler Transform from `(text, sa)`.
pub fn build_bwt(text: &[u8], sa: &[u32]) -> Vec<u8> {
    let n = text.len();
    let mut bwt = Vec::with_capacity(n);
    for &pos in sa {
        let p = pos as usize;
        let prev = if p == 0 { n - 1 } else { p - 1 };
        bwt.push(text[prev]);
    }
    bwt
}
