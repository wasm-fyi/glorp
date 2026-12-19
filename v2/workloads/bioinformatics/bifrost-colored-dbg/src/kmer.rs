use core::arch::wasm32::*;
use core::hash::{BuildHasher, Hasher};
use xxhash_rust::xxh3::xxh3_64_with_seed;

pub const K: usize = 21;
pub const M: usize = 11;
pub const K_MASK: u64 = (1u64 << (2 * K)) - 1;
pub const M_MASK: u64 = (1u64 << (2 * M)) - 1;

/// Deterministic XXH3-64 hasher for `hashbrown::HashMap`.
#[derive(Clone, Default)]
pub struct Xxh3BuildHasher;

pub struct Xxh3Hasher {
    val: u64,
}

impl BuildHasher for Xxh3BuildHasher {
    type Hasher = Xxh3Hasher;
    #[inline]
    fn build_hasher(&self) -> Self::Hasher {
        Xxh3Hasher { val: 0 }
    }
}

impl Hasher for Xxh3Hasher {
    #[inline]
    fn finish(&self) -> u64 {
        self.val
    }
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        self.val = xxh3_64_with_seed(bytes, self.val);
    }
    #[inline]
    fn write_u64(&mut self, i: u64) {
        self.val = xxh3_64_with_seed(&i.to_le_bytes(), self.val);
    }
    #[inline]
    fn write_u32(&mut self, i: u32) {
        self.val = xxh3_64_with_seed(&i.to_le_bytes(), self.val);
    }
}

/// Maps 2-bit base (A=0, C=1, G=2, T=3) to its complement (T=3, G=2, C=1, A=0).
#[inline(always)]
pub const fn comp_base(b: u8) -> u8 {
    3 - (b & 3)
}

/// Converts ASCII DNA bytes (`A/C/G/T`, upper or lower) into 2-bit codes (0/1/2/3)
/// using Wasm SIMD128 16-byte parallel lane comparisons.
/// Encoding: A->0, C->1, G->2, T->3.
pub fn encode_ascii_dna_simd128(ascii: &[u8]) -> Vec<u8> {
    let n = ascii.len();
    let mut out = vec![0u8; n];
    let mut i = 0usize;

    // In ASCII:
    // 'A'=65 (0x41), 'C'=67 (0x43), 'G'=71 (0x47), 'T'=84 (0x54)
    // Uppercase mask: & 0xDF
    // Parallel compare against 'C', 'G', 'T' and blend codes 1, 2, 3 (default 0 for 'A').
    let mask_upper = u8x16_splat(0xDF);
    let vc = u8x16_splat(b'C');
    let vg = u8x16_splat(b'G');
    let vt = u8x16_splat(b'T');
    let v0 = u8x16_splat(0);
    let v1 = u8x16_splat(1);
    let v2 = u8x16_splat(2);
    let v3 = u8x16_splat(3);

    while i + 16 <= n {
        // SAFETY: i + 16 <= n guarantees in-bounds unaligned 16-byte load/store.
        unsafe {
            let chunk = v128_load(ascii.as_ptr().add(i) as *const v128);
            let up = v128_and(chunk, mask_upper);
            let is_c = u8x16_eq(up, vc);
            let is_g = u8x16_eq(up, vg);
            let is_t = u8x16_eq(up, vt);
            let mut res = v128_bitselect(v1, v0, is_c);
            res = v128_bitselect(v2, res, is_g);
            res = v128_bitselect(v3, res, is_t);
            v128_store(out.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 16;
    }
    while i < n {
        out[i] = match ascii[i] & 0xDF {
            b'C' => 1,
            b'G' => 2,
            b'T' => 3,
            _ => 0,
        };
        i += 1;
    }
    out
}

/// Computes the exact reverse complement of a `len`-base 2-bit packed k-mer.
#[inline]
pub fn revcomp_packed(mut x: u64, len: usize) -> u64 {
    // Complement all 2-bit pairs, then reverse pair order.
    x = !x;
    // Reverse 2-bit pairs within 64 bits:
    x = ((x >> 2) & 0x3333_3333_3333_3333) | ((x & 0x3333_3333_3333_3333) << 2);
    x = ((x >> 4) & 0x0F0F_0F0F_0F0F_0F0F) | ((x & 0x0F0F_0F0F_0F0F_0F0F) << 4);
    x = ((x >> 8) & 0x00FF_00FF_00FF_00FF) | ((x & 0x00FF_00FF_00FF_00FF) << 8);
    x = ((x >> 16) & 0x0000_FFFF_0000_FFFF) | ((x & 0x0000_FFFF_0000_FFFF) << 16);
    x = (x >> 32) | (x << 32);
    x >> (64 - 2 * len)
}

/// Returns `(canonical_kmer, is_forward)` for a K-mer.
#[inline(always)]
pub fn canonical_kmer(fwd: u64) -> (u64, bool) {
    let rc = revcomp_packed(fwd, K);
    if fwd <= rc {
        (fwd, true)
    } else {
        (rc, false)
    }
}

/// Returns the canonical M-mer and its XXH3-64 priority score for minimizer selection.
#[inline(always)]
pub fn canonical_minimizer_hash(mmer: u64) -> (u64, u64) {
    let rc = revcomp_packed(mmer, M);
    let canon = if mmer <= rc { mmer } else { rc };
    let h = xxh3_64_with_seed(&canon.to_le_bytes(), 0xB1F5_0571_CAFE_BEEF);
    (canon, h)
}

/// Shifts a K-mer forward by appending 2-bit base `b` on the right.
#[inline(always)]
pub fn push_right_k(kmer: u64, b: u8) -> u64 {
    ((kmer << 2) | (b as u64 & 3)) & K_MASK
}

/// Extracts the leftmost 2-bit base of a K-mer.
#[inline(always)]
pub fn left_base_k(kmer: u64) -> u8 {
    ((kmer >> (2 * (K - 1))) & 3) as u8
}

/// Decodes a packed K-mer into `K` 2-bit base bytes (most-significant base first).
pub fn unpack_kmer(kmer: u64, out: &mut Vec<u8>) {
    for shift in (0..K).rev() {
        out.push(((kmer >> (2 * shift)) & 3) as u8);
    }
}

/// Packs a 2-bit base slice of length `K` into a `u64`.
#[inline]
pub fn pack_kmer_slice(bases: &[u8]) -> u64 {
    debug_assert!(bases.len() >= K);
    let mut v = 0u64;
    for &b in &bases[..K] {
        v = (v << 2) | (b as u64 & 3);
    }
    v
}

/// Computes the canonical minimizer (m = M) of a K-mer (which contains `K - M + 1` m-mers).
#[inline]
pub fn kmer_minimizer(kmer: u64) -> u64 {
    let mut best_hash = u64::MAX;
    let mut best_min = 0u64;
    let num_m = K - M + 1;
    for s in 0..num_m {
        let mmer = (kmer >> (2 * s)) & M_MASK;
        let (canon, h) = canonical_minimizer_hash(mmer);
        if h < best_hash || (h == best_hash && canon < best_min) {
            best_hash = h;
            best_min = canon;
        }
    }
    best_min
}

/// Reverse-complements a 2-bit base sequence into a newly allocated Vec.
pub fn revcomp_seq(seq: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(seq.len());
    for &b in seq.iter().rev() {
        out.push(comp_base(b));
    }
    out
}
