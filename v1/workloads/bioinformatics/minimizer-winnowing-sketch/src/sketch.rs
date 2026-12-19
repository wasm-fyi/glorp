use crate::deque::{DequeEntry, MonotonicDeque};
use crate::dna::{base_to_2bit, hash64_kmer};

#[derive(Clone, Copy, Default)]
pub struct Minimizer {
    pub hash: u64,
    pub pos: u32,
    pub strand: u8,
}

/// Extracts (w, k)-minimizers using rolling canonical 2-bit k-mer hashing and a circular monotonic deque.
pub fn extract_minimizers(
    seq: &[u8],
    k: usize,
    w: usize,
    deque: &mut MonotonicDeque,
    out: &mut [Minimizer],
) -> usize {
    if k == 0 || k > 31 || w == 0 || w >= 64 || seq.len() < k {
        return 0;
    }
    deque.reset();

    let mask: u64 = (1u64 << (2 * k)) - 1;
    let shift: u32 = (2 * (k - 1)) as u32;

    let mut fwd: u64 = 0;
    let mut rev: u64 = 0;
    let mut valid_run: usize = 0;
    let mut kmer_idx: u32 = 0;
    let mut emitted: usize = 0;
    let mut last_emitted_pos: u32 = u32::MAX;

    for &b in seq.iter() {
        let c = base_to_2bit(b);
        if c < 4 {
            fwd = ((fwd << 2) | (c as u64)) & mask;
            rev = (rev >> 2) | (((3u64 ^ (c as u64))) << shift);
            valid_run += 1;

            if valid_run >= k {
                let (canon, strand) = if fwd <= rev { (fwd, 0u8) } else { (rev, 1u8) };
                let h = hash64_kmer(canon, mask);

                let entry = DequeEntry {
                    hash: h,
                    pos: kmer_idx,
                    strand,
                };
                if kmer_idx >= w as u32 {
                    deque.evict_expired(kmer_idx - (w as u32) + 1);
                }
                deque.push_rightmost_min(entry);

                // Emit once the first full window of size w is populated (or if sequence is shorter than k+w-1, at end)
                if valid_run >= k + w - 1 {
                    let best = deque.front();
                    if best.pos != last_emitted_pos {
                        if emitted < out.len() {
                            out[emitted] = Minimizer {
                                hash: best.hash,
                                pos: best.pos,
                                strand: best.strand,
                            };
                            emitted += 1;
                        }
                        last_emitted_pos = best.pos;
                    }
                }
                kmer_idx += 1;
            }
        } else {
            fwd = 0;
            rev = 0;
            valid_run = 0;
            deque.reset();
            last_emitted_pos = u32::MAX;
        }
    }

    // Handle edge case where valid_run >= k but < k + w - 1
    if emitted == 0 && !deque.is_empty() && !out.is_empty() {
        let best = deque.front();
        out[0] = Minimizer {
            hash: best.hash,
            pos: best.pos,
            strand: best.strand,
        };
        emitted = 1;
    }

    emitted
}

/// Brute-force O(n * w) window-minimum reference implementation for invariant verification.
pub fn verify_against_bruteforce(seq: &[u8], k: usize, w: usize, deque: &mut MonotonicDeque) -> bool {
    if seq.len() < k + w - 1 || k > 31 {
        return false;
    }
    let mask: u64 = (1u64 << (2 * k)) - 1;
    let shift: u32 = (2 * (k - 1)) as u32;

    let mut kmer_hashes = [0u64; 256];
    let n_kmers = seq.len() - k + 1;
    if n_kmers > 256 {
        return false;
    }

    let mut fwd: u64 = 0;
    let mut rev: u64 = 0;
    for (idx, &b) in seq.iter().enumerate() {
        let c = base_to_2bit(b);
        if c >= 4 {
            return false;
        }
        fwd = ((fwd << 2) | (c as u64)) & mask;
        rev = (rev >> 2) | (((3u64 ^ (c as u64))) << shift);
        if idx + 1 >= k {
            let canon = if fwd <= rev { fwd } else { rev };
            kmer_hashes[idx + 1 - k] = hash64_kmer(canon, mask);
        }
    }

    let mut expected = [0u32; 256];
    let mut exp_len = 0usize;
    let mut prev_pos = u32::MAX;
    for win_start in 0..=(n_kmers - w) {
        let mut best_h = u64::MAX;
        let mut best_p = 0u32;
        for off in 0..w {
            let h = kmer_hashes[win_start + off];
            if h <= best_h {
                best_h = h;
                best_p = (win_start + off) as u32;
            }
        }
        if best_p != prev_pos {
            expected[exp_len] = best_p;
            exp_len += 1;
            prev_pos = best_p;
        }
    }

    let mut got = [Minimizer::default(); 256];
    let got_len = extract_minimizers(seq, k, w, deque, &mut got);
    if got_len != exp_len {
        return false;
    }
    for i in 0..exp_len {
        if got[i].pos != expected[i] {
            return false;
        }
    }
    true
}

/// In-place insertion/heapsort of u64 hashes for set containment / Jaccard estimation.
pub fn sort_u64(arr: &mut [u64]) {
    let n = arr.len();
    if n <= 1 {
        return;
    }
    // Heapsort (O(n log n) worst-case, zero recursion, zero stack bloat)
    for start in (0..n / 2).rev() {
        sift_down(arr, start, n);
    }
    for end in (1..n).rev() {
        arr.swap(0, end);
        sift_down(arr, 0, end);
    }
}

fn sift_down(arr: &mut [u64], mut root: usize, end: usize) {
    loop {
        let left = root * 2 + 1;
        if left >= end {
            break;
        }
        let mut swap = root;
        if arr[swap] < arr[left] {
            swap = left;
        }
        let right = left + 1;
        if right < end && arr[swap] < arr[right] {
            swap = right;
        }
        if swap == root {
            break;
        }
        arr.swap(root, swap);
        root = swap;
    }
}

/// Counts shared unique hashes between two sorted hash slices.
pub fn sorted_intersection_count(a: &[u64], b: &[u64]) -> usize {
    let mut i = 0;
    let mut j = 0;
    let mut hits = 0;
    while i < a.len() && j < b.len() {
        if a[i] == b[j] {
            let v = a[i];
            hits += 1;
            while i < a.len() && a[i] == v {
                i += 1;
            }
            while j < b.len() && b[j] == v {
                j += 1;
            }
        } else if a[i] < b[j] {
            i += 1;
        } else {
            j += 1;
        }
    }
    hits
}
