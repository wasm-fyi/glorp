use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;

use crate::sequence::{BASE_N, GAP_PENALTY};

const NEG_INF: i16 = -16384;

pub struct NwAlignmentStats {
    pub score: i16,
    pub cells_evaluated: u32,
    pub pruned_cells: u32,
    pub matches: u16,
    pub mismatches: u16,
    pub indels: u16,
}

#[inline(always)]
unsafe fn simd_subst_8(va: v128, vb: v128) -> v128 {
    // va, vb hold 8 i16 lanes with base codes 0..4
    let v_match = i16x8_splat(5);
    let v_trans = i16x8_splat(-2);
    let v_tvers = i16x8_splat(-4);
    let v_npen = i16x8_splat(-1);
    let v_two = i16x8_splat(2);
    let v_n = i16x8_splat(BASE_N as i16);

    let eq = i16x8_eq(va, vb);
    let xor_ab = v128_xor(va, vb);
    let is_trans = i16x8_eq(xor_ab, v_two);
    let is_n = v128_or(i16x8_eq(va, v_n), i16x8_eq(vb, v_n));

    let mut score = v128_bitselect(v_trans, v_tvers, is_trans);
    score = v128_bitselect(v_match, score, eq);
    score = v128_bitselect(v_npen, score, is_n);
    score
}

/// Anti-diagonal SIMD128 wavefront Needleman-Wunsch with geometric band + adaptive X-drop pruning.
/// Set `band_width >= max(m, n)` and `x_drop = i16::MAX` for exact unpruned global NW.
pub fn align_antidiagonal_simd(
    a: &[u8],
    b: &[u8],
    band_width: usize,
    x_drop: i16,
) -> NwAlignmentStats {
    let m = a.len();
    let n = b.len();
    let pad = 16usize;

    // Pad `a` and reversed `b` so 8-byte SIMD loads never read out of bounds
    let mut a_pad = vec![BASE_N; m + pad];
    a_pad[..m].copy_from_slice(a);

    let mut b_rev = vec![BASE_N; n + pad];
    for j in 0..n {
        b_rev[n - 1 - j] = b[j];
    }

    // Skewed anti-diagonal buffers indexed by row `i` in 0..=m (+pad)
    let stride = m + 1 + pad;
    let mut prev2 = vec![NEG_INF; stride];
    let mut prev1 = vec![NEG_INF; stride];
    let mut curr = vec![NEG_INF; stride];

    // Diagonal d = 0: H[0][0] = 0
    prev2[0] = 0;

    // Diagonal d = 1: H[1][0] = GAP, H[0][1] = GAP
    if m >= 1 {
        prev1[1] = GAP_PENALTY;
    }
    if n >= 1 {
        prev1[0] = GAP_PENALTY;
    }

    let v_gap = i16x8_splat(GAP_PENALTY);
    let mut cells_evaluated: u32 = 0;
    let mut pruned_cells: u32 = 0;

    // Active row range [act_lo, act_hi] propagated across anti-diagonals
    let mut act_lo: usize = 0;
    let mut act_hi: usize = 1.min(m);

    // Also record every diagonal's row slice when computing exact/banded traceback on small/medium pairs
    let mut diag_rows: Vec<(usize, usize, Vec<i16>)> = Vec::with_capacity(m + n + 1);
    diag_rows.push((0, 0, vec![0]));
    diag_rows.push((0, 1.min(m), vec![prev1[0], prev1[1.min(m)]]));

    for d in 2..=(m + n) {
        curr.fill(NEG_INF);

        // Boundary conditions on diagonal d:
        // (i = d, j = 0) -> H[d][0] = d * GAP if d <= m
        if d <= m && d <= band_width {
            curr[d] = (d as i16).saturating_mul(GAP_PENALTY);
        }
        // (i = 0, j = d) -> H[0][d] = d * GAP if d <= n
        if d <= n && d <= band_width {
            curr[0] = (d as i16).saturating_mul(GAP_PENALTY);
        }

        // Valid interior cells on diagonal d have i in [i_min, i_max]
        let mut i_min = if d > n { d - n } else { 1 };
        let mut i_max = (d - 1).min(m);

        // Enforce geometric band |i - j| = |2*i - d| <= band_width
        let band_lo = (d.saturating_sub(band_width) + 1) / 2;
        let band_hi = (d + band_width) / 2;
        let geom_count = if i_max >= i_min { i_max - i_min + 1 } else { 0 };
        i_min = i_min.max(band_lo).max(act_lo);
        i_max = i_max.min(band_hi).min(act_hi + 1);

        if i_min <= i_max {
            let active_count = i_max - i_min + 1;
            pruned_cells += (geom_count.saturating_sub(active_count)) as u32;

            let mut diag_max = NEG_INF;
            let mut i = i_min;
            while i <= i_max {
                unsafe {
                    // Load H[i-1..i+6][j-1..j-8] from prev2[i-1..]
                    let p_diag = v128_load(prev2.as_ptr().add(i - 1) as *const v128);
                    // Load H[i-1..i+6][j..j-7] from prev1[i-1..]
                    let p_up = v128_load(prev1.as_ptr().add(i - 1) as *const v128);
                    // Load H[i..i+7][j-1..j-8] from prev1[i..]
                    let p_left = v128_load(prev1.as_ptr().add(i) as *const v128);

                    // Load 8 bases of A[i-1..i+6] and B_rev[n - d + i .. n - d + i + 7]
                    let a_raw = v128_load64_zero(a_pad.as_ptr().add(i - 1) as *const u64);
                    let b_off = n + i - d;
                    let b_raw = v128_load64_zero(b_rev.as_ptr().add(b_off) as *const u64);

                    // Sign-extend i8x16 -> i16x8 (actively exercises Wasm sign-ext + SIMD128)
                    let va = i16x8_extend_low_i8x16(a_raw);
                    let vb = i16x8_extend_low_i8x16(b_raw);
                    let vsub = simd_subst_8(va, vb);

                    let cand_diag = i16x8_add(p_diag, vsub);
                    let cand_up = i16x8_add(p_up, v_gap);
                    let cand_left = i16x8_add(p_left, v_gap);
                    let best = i16x8_max(cand_diag, i16x8_max(cand_up, cand_left));

                    v128_store(curr.as_mut_ptr().add(i) as *mut v128, best);
                }

                let chunk_end = (i + 8).min(i_max + 1);
                for k in i..chunk_end {
                    if curr[k] > diag_max {
                        diag_max = curr[k];
                    }
                    cells_evaluated += 1;
                }
                i += 8;
            }

            // Clear any SIMD overshoot past i_max
            for k in (i_max + 1)..(i_max + 9).min(stride) {
                curr[k] = NEG_INF;
            }

            // Adaptive X-drop pruning on active row range for next anti-diagonal
            if x_drop < i16::MAX / 2 && diag_max > NEG_INF / 2 {
                let threshold = diag_max - x_drop;
                let mut new_lo = i_min;
                while new_lo <= i_max && curr[new_lo] < threshold {
                    new_lo += 1;
                }
                let mut new_hi = i_max;
                while new_hi > new_lo && curr[new_hi] < threshold {
                    new_hi -= 1;
                }
                act_lo = new_lo;
                act_hi = new_hi;
            } else {
                act_lo = i_min.saturating_sub(1);
                act_hi = i_max;
            }
        } else {
            pruned_cells += geom_count as u32;
        }

        // Save active slice of diagonal `d` for traceback reconstruction
        let save_lo = if d <= n && d <= band_width { 0 } else { i_min };
        let save_hi = if d <= m && d <= band_width { d } else { i_max };
        if save_lo <= save_hi && save_hi <= m {
            diag_rows.push((save_lo, save_hi, curr[save_lo..=save_hi].to_vec()));
        } else {
            diag_rows.push((1, 0, Vec::new()));
        }

        // Rotate diagonal buffers: prev2 <- prev1 <- curr
        core::mem::swap(&mut prev2, &mut prev1);
        core::mem::swap(&mut prev1, &mut curr);
    }

    let final_score = prev1[m];

    // Traceback from (m, n) on diagonal d = m + n using stored diagonal slices
    let mut matches: u16 = 0;
    let mut mismatches: u16 = 0;
    let mut indels: u16 = 0;

    if final_score > NEG_INF / 2 {
        let mut ti = m;
        let mut tj = n;
        let get_cell = |d_idx: usize, row_i: usize| -> i16 {
            let (lo, hi, ref buf) = diag_rows[d_idx];
            if row_i >= lo && row_i <= hi {
                buf[row_i - lo]
            } else {
                NEG_INF
            }
        };

        while ti > 0 || tj > 0 {
            let d_idx = ti + tj;
            let cur_val = get_cell(d_idx, ti);
            if ti > 0 && tj > 0 {
                let s = crate::sequence::subst_score_scalar(a[ti - 1], b[tj - 1]);
                if cur_val == get_cell(d_idx - 2, ti - 1) + s {
                    if a[ti - 1] == b[tj - 1] && a[ti - 1] != BASE_N {
                        matches += 1;
                    } else {
                        mismatches += 1;
                    }
                    ti -= 1;
                    tj -= 1;
                    continue;
                }
            }
            if ti > 0 && cur_val == get_cell(d_idx - 1, ti - 1) + GAP_PENALTY {
                indels += 1;
                ti -= 1;
            } else if tj > 0 {
                indels += 1;
                tj -= 1;
            } else {
                break;
            }
        }
    }

    NwAlignmentStats {
        score: final_score,
        cells_evaluated,
        pruned_cells,
        matches,
        mismatches,
        indels,
    }
}
