use core::arch::wasm32::*;
use nalgebra::DMatrix;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[derive(Clone, Copy, Debug)]
pub enum KernelKind {
    GaussianRbf,
    CyclicGibbs,
    ClusterBridge,
}

pub struct SinkhornOutput {
    pub matrix: DMatrix<f64>,
    pub iters: usize,
    pub max_row_err: f64,
    pub max_col_err: f64,
}

/// Sums a contiguous slice of `f64` values using Wasm 3.0 `f64x2_relaxed_madd`.
#[inline]
pub fn simd_sum_f64(xs: &[f64]) -> f64 {
    let mut acc = f64x2_splat(0.0);
    let ones = f64x2_splat(1.0);
    let mut i = 0;
    while i + 2 <= xs.len() {
        let v = unsafe { v128_load(xs.as_ptr().add(i) as *const v128) };
        acc = f64x2_relaxed_madd(v, ones, acc);
        i += 2;
    }
    let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    while i < xs.len() {
        sum += xs[i];
        i += 1;
    }
    sum
}

/// Computes the maximum absolute deviation from 1.0 over a slice using relaxed SIMD.
#[inline]
fn simd_max_unit_err(xs: &[f64]) -> f64 {
    let v_one = f64x2_splat(1.0);
    let mut v_max = f64x2_splat(0.0);
    let mut i = 0;
    while i + 2 <= xs.len() {
        let v = unsafe { v128_load(xs.as_ptr().add(i) as *const v128) };
        let err = f64x2_abs(f64x2_sub(v, v_one));
        v_max = f64x2_relaxed_max(v_max, err);
        i += 2;
    }
    let mut m = f64x2_extract_lane::<0>(v_max).max(f64x2_extract_lane::<1>(v_max));
    while i < xs.len() {
        let e = (xs[i] - 1.0).abs();
        if e > m {
            m = e;
        }
        i += 1;
    }
    m
}

/// Generates a deterministic random permutation of `0..n` via Fisher-Yates shuffle.
pub fn random_permutation(n: usize, rng: &mut ChaCha8Rng) -> Vec<usize> {
    let mut p: Vec<usize> = (0..n).collect();
    for i in (1..n).rev() {
        let j = (rng.next_u64() as usize) % (i + 1);
        p.swap(i, j);
    }
    p
}

#[inline]
fn next_unit_f64(rng: &mut ChaCha8Rng) -> f64 {
    // 53-bit uniform in [0, 1)
    let bits = rng.next_u64() >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

/// Balances a non-negative `DMatrix<f64>` into a doubly-stochastic matrix using
/// Sinkhorn-Knopp alternating row and column scaling.
pub fn sinkhorn_knopp_balance(
    mut mat: DMatrix<f64>,
    max_iters: usize,
    tol: f64,
) -> SinkhornOutput {
    let n = mat.nrows();
    debug_assert_eq!(n, mat.ncols());

    let mut row_sums = vec![0.0f64; n];
    let mut col_sums = vec![0.0f64; n];
    let mut iters = 0usize;
    let mut max_row_err = f64::INFINITY;
    let mut max_col_err = f64::INFINITY;

    for iter in 0..max_iters {
        iters = iter + 1;

        // Row normalization
        row_sums.fill(0.0);
        for j in 0..n {
            let col = mat.column(j);
            for i in 0..n {
                row_sums[i] += col[i];
            }
        }
        for j in 0..n {
            let mut col = mat.column_mut(j);
            for i in 0..n {
                let s = row_sums[i];
                if s > 1e-30 {
                    col[i] /= s;
                }
            }
        }

        // Column normalization (contiguous columns via relaxed SIMD sum)
        for j in 0..n {
            let s = simd_sum_f64(mat.column(j).as_slice());
            col_sums[j] = s;
            if s > 1e-30 {
                let inv = 1.0 / s;
                let v_inv = f64x2_splat(inv);
                let mut col = mat.column_mut(j);
                let col_slice = col.as_mut_slice();
                let mut i = 0;
                while i + 2 <= n {
                    let v = unsafe { v128_load(col_slice.as_ptr().add(i) as *const v128) };
                    let scaled = f64x2_mul(v, v_inv);
                    unsafe { v128_store(col_slice.as_mut_ptr().add(i) as *mut v128, scaled) };
                    i += 2;
                }
                while i < n {
                    col_slice[i] *= inv;
                    i += 1;
                }
            }
        }

        // Measure post-column-scaling row & column marginal errors
        row_sums.fill(0.0);
        for j in 0..n {
            let col = mat.column(j);
            for i in 0..n {
                row_sums[i] += col[i];
            }
            col_sums[j] = simd_sum_f64(col.as_slice());
        }

        max_row_err = simd_max_unit_err(&row_sums);
        max_col_err = simd_max_unit_err(&col_sums);
        if max_row_err <= tol && max_col_err <= tol {
            break;
        }
    }

    SinkhornOutput {
        matrix: mat,
        iters,
        max_row_err,
        max_col_err,
    }
}

/// Synthesizes a sparse, guaranteed-feasible non-negative kernel matrix and balances
/// it into a doubly-stochastic matrix via Sinkhorn-Knopp scaling.
pub fn synthesize_sinkhorn_matrix(
    n: usize,
    kind: KernelKind,
    seed: u64,
) -> SinkhornOutput {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut k_mat = DMatrix::<f64>::zeros(n, n);

    // Plant two cyclic permutation backbones so the sparse support graph is strongly
    // connected and strictly satisfies Hall's marriage condition.
    let perm_a = random_permutation(n, &mut rng);
    let perm_b = random_permutation(n, &mut rng);
    for i in 0..n {
        k_mat[(i, perm_a[i])] += 0.35 + 0.35 * next_unit_f64(&mut rng);
        k_mat[(i, perm_b[i])] += 0.25 + 0.25 * next_unit_f64(&mut rng);
    }

    match kind {
        KernelKind::GaussianRbf => {
            let mut xs = Vec::with_capacity(n);
            let mut ys = Vec::with_capacity(n);
            for i in 0..n {
                let angle = (i as f64) * (core::f64::consts::TAU / (n as f64));
                let r1 = 1.0 + 0.25 * next_unit_f64(&mut rng);
                let r2 = 1.0 + 0.25 * next_unit_f64(&mut rng);
                xs.push((r1 * angle.cos(), r1 * angle.sin()));
                ys.push((
                    r2 * (angle + 0.18).cos(),
                    r2 * (angle + 0.18).sin(),
                ));
            }
            let sigma2 = 0.65;
            for i in 0..n {
                let mut scores: Vec<(usize, f64)> = (0..n)
                    .map(|j| {
                        let dx = xs[i].0 - ys[j].0;
                        let dy = xs[i].1 - ys[j].1;
                        let w = (-(dx * dx + dy * dy) / (2.0 * sigma2)).exp();
                        (j, w)
                    })
                    .collect();
                scores.sort_by(|a, b| b.1.total_cmp(&a.1));
                for &(j, w) in scores.iter().take(6) {
                    k_mat[(i, j)] += w;
                }
            }
        }
        KernelKind::CyclicGibbs => {
            let tau = 2.2;
            for i in 0..n {
                for offset in -3isize..=3isize {
                    let j = ((i as isize + offset).rem_euclid(n as isize)) as usize;
                    let dist = offset.unsigned_abs() as f64 + 0.4 * next_unit_f64(&mut rng);
                    k_mat[(i, j)] += (-dist / tau).exp();
                }
                for _ in 0..3 {
                    let j = (rng.next_u64() as usize) % n;
                    k_mat[(i, j)] += 0.2 + 0.4 * next_unit_f64(&mut rng);
                }
            }
        }
        KernelKind::ClusterBridge => {
            let blocks = 4;
            let block_sz = (n / blocks).max(1);
            for i in 0..n {
                let bi = i / block_sz;
                for j in 0..n {
                    let bj = j / block_sz;
                    if bi == bj {
                        let gap = (i.abs_diff(j)) as f64;
                        k_mat[(i, j)] += (-0.35 * gap).exp() * (0.5 + 0.5 * next_unit_f64(&mut rng));
                    }
                }
                // Sparse inter-cluster bridges
                for b in 0..blocks {
                    if b != bi {
                        let j = (b * block_sz + ((rng.next_u64() as usize) % block_sz)).min(n - 1);
                        k_mat[(i, j)] += 0.15 + 0.25 * next_unit_f64(&mut rng);
                    }
                }
            }
        }
    }

    sinkhorn_knopp_balance(k_mat, 250, 1e-11)
}

/// Synthesizes an exact doubly-stochastic matrix as a planted convex mixture of
/// `num_perms` random permutation matrices.
pub fn synthesize_planted_mixture(n: usize, num_perms: usize, seed: u64) -> DMatrix<f64> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut weights = Vec::with_capacity(num_perms);
    let mut sum_w = 0.0f64;
    for _ in 0..num_perms {
        let u = 0.15 + next_unit_f64(&mut rng);
        let w = u * u;
        weights.push(w);
        sum_w += w;
    }
    let inv = 1.0 / sum_w;
    for w in &mut weights {
        *w *= inv;
    }

    let mut mat = DMatrix::<f64>::zeros(n, n);
    for &w in &weights {
        let perm = random_permutation(n, &mut rng);
        for (i, &j) in perm.iter().enumerate() {
            mat[(i, j)] += w;
        }
    }
    mat
}
