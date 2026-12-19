use core::arch::wasm32::*;
use nalgebra::DMatrix;
use smallvec::SmallVec;

use crate::bipartite::{find_best_birkhoff_matching, MatchingWorkspace};
use crate::sinkhorn::simd_sum_f64;

#[derive(Clone, Debug)]
pub struct BvnTerm {
    pub weight: f64,
    pub perm: SmallVec<[u16; 32]>,
}

pub struct BvnResult {
    pub terms: Vec<BvnTerm>,
    pub num_iterations: usize,
    pub hopcroft_karp_calls: usize,
    pub cycle_improvements: usize,
    pub total_weight: f64,
    pub frob_error: f64,
    pub max_entry_error: f64,
    pub max_marginal_error: f64,
    pub support_nnz: u32,
    pub simd_metric_hash: u64,
}

#[inline]
fn residual_max_entry(mat: &DMatrix<f64>) -> f64 {
    let slice = mat.as_slice();
    let mut vmax = f64x2_splat(0.0);
    let mut i = 0;
    while i + 2 <= slice.len() {
        let v = unsafe { v128_load(slice.as_ptr().add(i) as *const v128) };
        vmax = f64x2_relaxed_max(vmax, v);
        i += 2;
    }
    let mut m = f64x2_extract_lane::<0>(vmax).max(f64x2_extract_lane::<1>(vmax));
    while i < slice.len() {
        if slice[i] > m {
            m = slice[i];
        }
        i += 1;
    }
    m
}

/// Evaluates Frobenius reconstruction error `||A_orig - A_rec||_F`, infinity error,
/// support sparsity count, and relaxed-SIMD quantized digest over contiguous column storage.
fn verify_reconstruction_simd(
    a_orig: &DMatrix<f64>,
    a_rec: &DMatrix<f64>,
) -> (f64, f64, f64, u32, u64) {
    let n = a_orig.nrows();
    let orig_slice = a_orig.as_slice();
    let rec_slice = a_rec.as_slice();
    let len = orig_slice.len();

    let mut v_sq_err = f64x2_splat(0.0);
    let mut v_max_err = f64x2_splat(0.0);

    let mut i = 0;
    while i + 2 <= len {
        let vo = unsafe { v128_load(orig_slice.as_ptr().add(i) as *const v128) };
        let vr = unsafe { v128_load(rec_slice.as_ptr().add(i) as *const v128) };
        let diff = f64x2_sub(vo, vr);
        v_sq_err = f64x2_relaxed_madd(diff, diff, v_sq_err);
        v_max_err = f64x2_relaxed_max(v_max_err, f64x2_abs(diff));
        i += 2;
    }

    let mut sq_err = f64x2_extract_lane::<0>(v_sq_err) + f64x2_extract_lane::<1>(v_sq_err);
    let mut max_err =
        f64x2_extract_lane::<0>(v_max_err).max(f64x2_extract_lane::<1>(v_max_err));
    while i < len {
        let d = orig_slice[i] - rec_slice[i];
        sq_err += d * d;
        let ad = d.abs();
        if ad > max_err {
            max_err = ad;
        }
        i += 1;
    }

    // Relaxed-SIMD f32x4 + i32x4 support-counting and quantized reconstruction digest
    let v_scale = f32x4_splat(1000.0);
    let v_half = f32x4_splat(0.5);
    let v_zero = f32x4_splat(0.0);
    let v_cap = f32x4_splat(1000.0);
    let v_eps = f32x4_splat(1e-5);
    let v_ones = i32x4_splat(1);
    let v_zeros = i32x4_splat(0);

    let mut nnz_acc = i32x4_splat(0);
    let mut q_hash: u64 = 0x9e37_79b9_7f4a_7c15;

    let mut k = 0;
    while k + 4 <= len {
        let vr4 = f32x4(
            rec_slice[k] as f32,
            rec_slice[k + 1] as f32,
            rec_slice[k + 2] as f32,
            rec_slice[k + 3] as f32,
        );
        let clamped = f32x4_relaxed_min(f32x4_relaxed_max(vr4, v_zero), v_cap);
        let q = i32x4_relaxed_trunc_f32x4(f32x4_relaxed_madd(clamped, v_scale, v_half));
        let mask = f32x4_gt(vr4, v_eps);
        let active = i32x4_relaxed_laneselect(v_ones, v_zeros, mask);
        nnz_acc = i32x4_add(nnz_acc, active);

        let mut q_lanes = [0i32; 4];
        unsafe { v128_store(q_lanes.as_mut_ptr() as *mut v128, q) };
        for lane in q_lanes {
            q_hash = q_hash
                .wrapping_mul(0x1000_0000_01b3)
                .wrapping_add(lane as u64);
        }
        k += 4;
    }

    let mut nnz_lanes = [0i32; 4];
    unsafe { v128_store(nnz_lanes.as_mut_ptr() as *mut v128, nnz_acc) };
    let mut support_nnz = (nnz_lanes[0] + nnz_lanes[1] + nnz_lanes[2] + nnz_lanes[3]) as u32;
    while k < len {
        let r = rec_slice[k] as f32;
        if r > 1e-5 {
            support_nnz += 1;
        }
        let q = (r.clamp(0.0, 1000.0) * 1000.0 + 0.5) as i32;
        q_hash = q_hash
            .wrapping_mul(0x1000_0000_01b3)
            .wrapping_add(q as u64);
        k += 1;
    }

    // Marginal verification on A_rec
    let mut row_sums = vec![0.0f64; n];
    let mut max_marginal_err = 0.0f64;
    for j in 0..n {
        let col_view = a_rec.column(j);
        let col = col_view.as_slice();
        let cs = simd_sum_f64(col);
        let ce = (cs - 1.0).abs();
        if ce > max_marginal_err {
            max_marginal_err = ce;
        }
        for r in 0..n {
            row_sums[r] += col[r];
        }
    }
    for &rs in &row_sums {
        let re = (rs - 1.0).abs();
        if re > max_marginal_err {
            max_marginal_err = re;
        }
    }

    (
        sq_err.sqrt(),
        max_err,
        max_marginal_err,
        support_nnz,
        q_hash,
    )
}

/// Decomposes a doubly-stochastic matrix `a_orig` into a sparse convex combination of
/// permutation matrices `sum_k theta_k * P_k` via Hopcroft-Karp + Birkhoff+ bottleneck
/// selection and alternating-cycle augmentation.
pub fn decompose_bvn(a_orig: &DMatrix<f64>) -> BvnResult {
    let n = a_orig.nrows();
    debug_assert_eq!(n, a_orig.ncols());

    let mut residual = a_orig.clone();
    let mut ws = MatchingWorkspace::new(n);
    let mut terms: Vec<BvnTerm> = Vec::new();

    let eps_support = 1e-11;
    let eps_clean = 1e-13;
    let max_iters = n * n + 16;

    let mut num_iterations = 0usize;
    let mut hopcroft_karp_calls = 0usize;
    let mut cycle_improvements = 0usize;

    for _ in 0..max_iters {
        if residual_max_entry(&residual) <= eps_support {
            break;
        }

        let outcome = find_best_birkhoff_matching(&residual, &mut ws, eps_support);
        hopcroft_karp_calls += outcome.hk_calls;
        cycle_improvements += outcome.cycle_improvements;

        let Some(perm) = outcome.perm else {
            break;
        };

        let mut theta = f64::INFINITY;
        let mut r_min = 0usize;
        for (i, &c) in perm.iter().enumerate() {
            let val = residual[(i, c as usize)];
            if val < theta {
                theta = val;
                r_min = i;
            }
        }
        if !theta.is_finite() || theta <= eps_support {
            break;
        }

        for (i, &c) in perm.iter().enumerate() {
            let j = c as usize;
            let next_val = residual[(i, j)] - theta;
            residual[(i, j)] = if i == r_min || next_val <= eps_clean {
                0.0
            } else {
                next_val
            };
        }

        if let Some(existing) = terms.iter_mut().find(|t| t.perm == perm) {
            existing.weight += theta;
        } else {
            terms.push(BvnTerm {
                weight: theta,
                perm,
            });
        }
        num_iterations += 1;
    }

    terms.sort_by(|a, b| a.perm.cmp(&b.perm));

    let mut a_rec = DMatrix::<f64>::zeros(n, n);
    let mut weights = Vec::with_capacity(terms.len());
    for term in &terms {
        weights.push(term.weight);
        for (i, &j) in term.perm.iter().enumerate() {
            a_rec[(i, j as usize)] += term.weight;
        }
    }
    let total_weight = simd_sum_f64(&weights);

    let (frob_error, max_entry_error, max_marginal_error, support_nnz, simd_metric_hash) =
        verify_reconstruction_simd(a_orig, &a_rec);

    BvnResult {
        terms,
        num_iterations,
        hopcroft_karp_calls,
        cycle_improvements,
        total_weight,
        frob_error,
        max_entry_error,
        max_marginal_error,
        support_nnz,
        simd_metric_hash,
    }
}
