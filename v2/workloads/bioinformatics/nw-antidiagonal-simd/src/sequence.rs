use alloc::vec;
use alloc::vec::Vec;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

/// Encodes DNA bases: A=0, C=1, G=2, T=3, N=4
/// Note: A(0)^G(2) == 2 and C(1)^T(3) == 2 (purine/pyrimidine transitions!)
pub const BASE_N: u8 = 4;

pub struct SeqPair {
    pub a: Vec<u8>,
    pub b: Vec<u8>,
}

pub fn generate_homologous_pairs(seed: u64, count: usize) -> Vec<SeqPair> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut pairs = Vec::with_capacity(count);

    for idx in 0..count {
        let len_a = 96 + ((rng.next_u32() as usize) % 97); // 96..192 bp
        let mut a = Vec::with_capacity(len_a);
        for _ in 0..len_a {
            let r = rng.next_u32() % 100;
            let base = if r < 2 {
                BASE_N
            } else {
                ((rng.next_u32()) & 3) as u8
            };
            a.push(base);
        }

        // Mutate `a` into `b` with biologically realistic SNPs, transitions, and short indels
        let mut b = Vec::with_capacity(len_a + 16);
        let div_rate = 6 + (idx % 12) as u32; // 6%..17% divergence
        let mut i = 0;
        while i < len_a {
            let roll = rng.next_u32() % 100;
            if roll < div_rate / 2 {
                // Transition (A<->G or C<->T)
                let base = if a[i] < 4 { a[i] ^ 2 } else { BASE_N };
                b.push(base);
                i += 1;
            } else if roll < div_rate {
                // Transversion
                let base = if a[i] < 4 { (a[i] + 1) & 3 } else { BASE_N };
                b.push(base);
                i += 1;
            } else if roll == div_rate && b.len() + 2 < 208 {
                // 1-2bp insertion
                b.push((rng.next_u32() & 3) as u8);
                b.push(a[i]);
                i += 1;
            } else if roll == div_rate + 1 && i + 1 < len_a {
                // 1bp deletion
                i += 1;
            } else {
                b.push(a[i]);
                i += 1;
            }
        }

        pairs.push(SeqPair { a, b });
    }

    pairs
}

#[inline(always)]
pub fn subst_score_scalar(x: u8, y: u8) -> i16 {
    if x == BASE_N || y == BASE_N {
        -1
    } else if x == y {
        5
    } else if (x ^ y) == 2 {
        -2 // Transition
    } else {
        -4 // Transversion
    }
}

pub const GAP_PENALTY: i16 = -6;

pub fn scalar_nw_score(a: &[u8], b: &[u8]) -> i16 {
    let m = a.len();
    let n = b.len();
    let mut prev = vec![0i16; n + 1];
    let mut curr = vec![0i16; n + 1];
    for j in 0..=n {
        prev[j] = (j as i16) * GAP_PENALTY;
    }
    for i in 1..=m {
        curr[0] = (i as i16) * GAP_PENALTY;
        let ai = a[i - 1];
        for j in 1..=n {
            let diag = prev[j - 1] + subst_score_scalar(ai, b[j - 1]);
            let up = prev[j] + GAP_PENALTY;
            let left = curr[j - 1] + GAP_PENALTY;
            curr[j] = diag.max(up).max(left);
        }
        prev.copy_from_slice(&curr);
    }
    prev[n]
}
