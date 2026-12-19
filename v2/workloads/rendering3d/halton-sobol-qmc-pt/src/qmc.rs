//! Burley (2020) Hash-based Owen-Scrambled Sobol QMC & Halton Sequences.
//! Uses Joe-Kuo Sobol direction numbers for 16 dimensions and SIMD128 4-dim batching.

use core::arch::wasm32::*;

/// Joe-Kuo Sobol direction numbers for dimensions 0..15 (32 bits each).
/// Dimension 0 is Van der Corput; dimensions 1..15 use primitive polynomials up to degree 5.
const SOBOL_POLY_DEG: [u32; 16] = [0, 1, 2, 3, 3, 4, 4, 5, 5, 5, 5, 5, 5, 6, 6, 6];
const SOBOL_POLY_A: [u32; 16] = [0, 0, 1, 1, 2, 1, 4, 2, 4, 7, 11, 13, 14, 1, 13, 16];
const SOBOL_INIT_M: [[u32; 6]; 16] = [
    [1, 0, 0, 0, 0, 0],     // dim 0 (unused)
    [1, 0, 0, 0, 0, 0],     // dim 1: s=1, a=0
    [1, 3, 0, 0, 0, 0],     // dim 2: s=2, a=1
    [1, 3, 1, 0, 0, 0],     // dim 3: s=3, a=1
    [1, 1, 1, 0, 0, 0],     // dim 4: s=3, a=2
    [1, 1, 3, 3, 0, 0],     // dim 5: s=4, a=1
    [1, 3, 5, 13, 0, 0],    // dim 6: s=4, a=4
    [1, 1, 5, 5, 17, 0],    // dim 7: s=5, a=2
    [1, 1, 5, 5, 5, 0],     // dim 8: s=5, a=4
    [1, 1, 7, 11, 19, 0],   // dim 9: s=5, a=7
    [1, 1, 5, 1, 1, 0],     // dim 10: s=5, a=11
    [1, 1, 1, 3, 11, 0],    // dim 11: s=5, a=13
    [1, 3, 5, 5, 31, 0],    // dim 12: s=5, a=14
    [1, 3, 3, 9, 7, 49],    // dim 13: s=6, a=1
    [1, 1, 1, 15, 21, 21],  // dim 14: s=6, a=13
    [1, 3, 1, 13, 27, 49],  // dim 15: s=6, a=16
];

pub struct SobolTable {
    pub dir: [[u32; 32]; 16],
}

impl SobolTable {
    pub const fn new() -> Self {
        let mut dir = [[0u32; 32]; 16];
        // Dim 0: standard Van der Corput
        let mut b = 0usize;
        while b < 32 {
            dir[0][b] = 1u32 << (31 - b);
            b += 1;
        }
        // Dims 1..15
        let mut d = 1usize;
        while d < 16 {
            let s = SOBOL_POLY_DEG[d] as usize;
            let a = SOBOL_POLY_A[d];
            let mut m = [0u32; 32];
            let mut i = 0usize;
            while i < s {
                m[i] = SOBOL_INIT_M[d][i];
                i += 1;
            }
            let mut i = s;
            while i < 32 {
                let mut val = m[i - s] ^ (m[i - s] << s);
                let mut k = 1usize;
                while k < s {
                    if ((a >> (s - 1 - k)) & 1) != 0 {
                        val ^= m[i - k] << k;
                    }
                    k += 1;
                }
                m[i] = val;
                i += 1;
            }
            let mut b = 0usize;
            while b < 32 {
                dir[d][b] = m[b] << (31 - b);
                b += 1;
            }
            d += 1;
        }
        Self { dir }
    }
}

pub static SOBOL_TABLE: SobolTable = SobolTable::new();

#[inline]
pub fn hash_u32(mut x: u32) -> u32 {
    x ^= x >> 16;
    x = x.wrapping_mul(0x7feb352du32);
    x ^= x >> 15;
    x = x.wrapping_mul(0x846ca68bu32);
    x ^= x >> 16;
    x
}

/// Laine-Karras (2011) permutation on reversed-bit integers (exact O(1) nested Owen scramble).
#[inline]
pub fn laine_karras_perm(mut x: u32, seed: u32) -> u32 {
    x = x.wrapping_add(seed);
    x ^= x.wrapping_mul(0x6c50b47cu32);
    x ^= x.wrapping_mul(0xb82f1e52u32);
    x ^= x.wrapping_mul(0xc7afe638u32);
    x ^= x.wrapping_mul(0x8d22f6e6u32);
    x
}

#[inline]
pub fn owen_scramble(x: u32, seed: u32) -> u32 {
    laine_karras_perm(x.reverse_bits(), seed).reverse_bits()
}

#[inline]
pub fn shuffled_sobol_u32(index: u32, dim: usize, scramble_seed: u32) -> u32 {
    let idx = owen_scramble(index, scramble_seed);
    let mut v = 0u32;
    let mut bits = idx;
    let row = &SOBOL_TABLE.dir[dim & 15];
    while bits != 0 {
        let tz = bits.trailing_zeros() as usize;
        v ^= row[tz];
        bits &= bits - 1;
    }
    let dim_seed = hash_u32(scramble_seed ^ ((dim as u32).wrapping_mul(0x9e3779b9u32)));
    owen_scramble(v, dim_seed)
}

#[inline]
pub fn sobol_f32(index: u32, dim: usize, scramble_seed: u32) -> f32 {
    let u = shuffled_sobol_u32(index, dim, scramble_seed);
    // Map to [0, 1) strictly < 1.0
    (u >> 8) as f32 * (1.0f32 / 16777216.0f32)
}

/// SIMD128 4-dimensional Owen-scrambled Sobol evaluation returning 4 floats in [0, 1).
#[inline]
pub fn sobol_f32x4(index: u32, base_dim: usize, scramble_seed: u32) -> [f32; 4] {
    let idx = owen_scramble(index, scramble_seed);
    let mut v0 = 0u32;
    let mut v1 = 0u32;
    let mut v2 = 0u32;
    let mut v3 = 0u32;
    let d0 = &SOBOL_TABLE.dir[(base_dim + 0) & 15];
    let d1 = &SOBOL_TABLE.dir[(base_dim + 1) & 15];
    let d2 = &SOBOL_TABLE.dir[(base_dim + 2) & 15];
    let d3 = &SOBOL_TABLE.dir[(base_dim + 3) & 15];

    let mut bits = idx;
    while bits != 0 {
        let tz = bits.trailing_zeros() as usize;
        v0 ^= d0[tz];
        v1 ^= d1[tz];
        v2 ^= d2[tz];
        v3 ^= d3[tz];
        bits &= bits - 1;
    }

    let s0 = hash_u32(scramble_seed ^ (((base_dim + 0) as u32).wrapping_mul(0x9e3779b9u32)));
    let s1 = hash_u32(scramble_seed ^ (((base_dim + 1) as u32).wrapping_mul(0x9e3779b9u32)));
    let s2 = hash_u32(scramble_seed ^ (((base_dim + 2) as u32).wrapping_mul(0x9e3779b9u32)));
    let s3 = hash_u32(scramble_seed ^ (((base_dim + 3) as u32).wrapping_mul(0x9e3779b9u32)));

    let o0 = (owen_scramble(v0, s0) >> 8) as i32;
    let o1 = (owen_scramble(v1, s1) >> 8) as i32;
    let o2 = (owen_scramble(v2, s2) >> 8) as i32;
    let o3 = (owen_scramble(v3, s3) >> 8) as i32;

    let iv = i32x4(o0, o1, o2, o3);
    let fv = f32x4_mul(f32x4_convert_i32x4(iv), f32x4_splat(1.0f32 / 16777216.0f32));
    [
        f32x4_extract_lane::<0>(fv),
        f32x4_extract_lane::<1>(fv),
        f32x4_extract_lane::<2>(fv),
        f32x4_extract_lane::<3>(fv),
    ]
}

/// Radical inverse in arbitrary prime base for Halton cross-validation.
pub fn halton_radical_inverse(mut index: u32, base: u32) -> f32 {
    let mut f = 1.0f64;
    let mut r = 0.0f64;
    let inv_base = 1.0f64 / (base as f64);
    while index > 0 {
        f *= inv_base;
        r += f * ((index % base) as f64);
        index /= base;
    }
    (r as f32).min(0.99999994f32)
}
