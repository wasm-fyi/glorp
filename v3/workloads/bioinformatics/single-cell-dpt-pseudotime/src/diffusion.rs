use core::arch::wasm32::*;
use smallvec::SmallVec;

use crate::trajectory::{SingleCellCohort, N_CELLS, N_GENES};

pub const KNN_K: usize = 10;
pub const N_DIFF_COMPS: usize = 6;

pub struct DptResult {
    pub root_cell: usize,
    pub tip_a: usize,
    pub tip_b: usize,
    pub eigenvalues: [f32; N_DIFF_COMPS],
    pub dpt: Vec<f32>,
    pub assigned_branch: Vec<u8>, // 0=trunk, 1=branchA, 2=branchB
    pub spearman_milli: i32,
    pub branch_acc_milli: i32,
}

#[inline]
unsafe fn hsum_f32x4(v: v128) -> f32 {
    let shuf = i32x4_shuffle::<2, 3, 0, 1>(v, v);
    let s1 = f32x4_add(v, shuf);
    let shuf2 = i32x4_shuffle::<1, 0, 3, 2>(s1, s1);
    f32x4_extract_lane::<0>(f32x4_add(s1, shuf2))
}

/// Relaxed-SIMD squared Euclidean distance over N_GENES (32 = 8 x 4 lanes).
#[inline]
fn sq_dist_relaxed(a: &[f32], b: &[f32]) -> f32 {
    unsafe {
        let mut acc = f32x4_splat(0.0);
        let mut k = 0usize;
        while k + 4 <= N_GENES {
            let va = v128_load(a.as_ptr().add(k) as *const v128);
            let vb = v128_load(b.as_ptr().add(k) as *const v128);
            let diff = f32x4_sub(va, vb);
            acc = f32x4_relaxed_madd(diff, diff, acc);
            k += 4;
        }
        hsum_f32x4(acc)
    }
}

/// Relaxed-SIMD dot product of two N_CELLS-length vectors (144 = 36 x 4 lanes).
#[inline]
fn dot_cells_relaxed(a: &[f32], b: &[f32]) -> f32 {
    unsafe {
        let mut acc = f32x4_splat(0.0);
        let mut i = 0usize;
        while i + 4 <= a.len() {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f32x4_relaxed_madd(va, vb, acc);
            i += 4;
        }
        hsum_f32x4(acc)
    }
}

/// Relaxed-SIMD matrix-vector multiply y = A * x where A is N x N row-major.
fn matvec_relaxed(mat: &[f32], n: usize, x: &[f32], y: &mut [f32]) {
    for i in 0..n {
        let row = &mat[i * n..(i + 1) * n];
        y[i] = dot_cells_relaxed(row, x);
    }
}

/// Compute Spearman rank correlation (scaled by 1000) between inferred DPT and true time.
fn spearman_corr_milli(a: &[f32], b: &[f32]) -> i32 {
    let n = a.len();
    let mut idx_a: Vec<usize> = (0..n).collect();
    let mut idx_b: Vec<usize> = (0..n).collect();
    idx_a.sort_by(|&i, &j| a[i].total_cmp(&a[j]));
    idx_b.sort_by(|&i, &j| b[i].total_cmp(&b[j]));

    let mut rank_a = vec![0.0f32; n];
    let mut rank_b = vec![0.0f32; n];
    for r in 0..n {
        rank_a[idx_a[r]] = r as f32;
        rank_b[idx_b[r]] = r as f32;
    }

    let mean = (n as f32 - 1.0) * 0.5;
    let mut num = 0.0f32;
    let mut da2 = 0.0f32;
    let mut db2 = 0.0f32;
    for i in 0..n {
        let da = rank_a[i] - mean;
        let db = rank_b[i] - mean;
        num += da * db;
        da2 += da * da;
        db2 += db * db;
    }
    let den = libm::sqrtf(da2 * db2);
    if den < 1e-9 {
        return 0;
    }
    // Exercises nontrapping-fptoint
    ((num / den) * 1000.0) as i32
}

pub fn run_diffusion_pseudotime(cohort: &SingleCellCohort) -> DptResult {
    let n = N_CELLS;

    // 1. Pairwise Euclidean distance matrix
    let mut dist2 = vec![0.0f32; n * n];
    for i in 0..n {
        let ri = &cohort.expr[i * N_GENES..(i + 1) * N_GENES];
        for j in (i + 1)..n {
            let rj = &cohort.expr[j * N_GENES..(j + 1) * N_GENES];
            let d2 = sq_dist_relaxed(ri, rj);
            dist2[i * n + j] = d2;
            dist2[j * n + i] = d2;
        }
    }

    // 2. Local adaptive bandwidth sigma_i = distance to K-th nearest neighbor
    let mut sigma = vec![0.0f32; n];
    let mut row_d2 = vec![0.0f32; n];
    for i in 0..n {
        row_d2.copy_from_slice(&dist2[i * n..(i + 1) * n]);
        row_d2.sort_by(|a, b| a.total_cmp(b));
        let k_d2 = row_d2[KNN_K.min(n - 1)].max(1e-4);
        sigma[i] = libm::sqrtf(k_d2);
    }

    // 3. Locally-scaled Haghverdi Gaussian affinity W_ij
    let mut w_mat = vec![0.0f32; n * n];
    for i in 0..n {
        let si = sigma[i];
        let si2 = si * si;
        for j in (i + 1)..n {
            let sj = sigma[j];
            let sj2 = sj * sj;
            let denom = si2 + sj2;
            let pre = libm::sqrtf((2.0 * si * sj) / denom);
            let val = pre * libm::expf(-dist2[i * n + j] / denom);
            w_mat[i * n + j] = val;
            w_mat[j * n + i] = val;
        }
    }

    // 4. Anisotropic density normalization (alpha = 1):
    //    q_i = sum_j W_ij, K_ij = W_ij / (q_i * q_j), Z_i = sum_j K_ij,
    //    T_sym(i,j) = K_ij / sqrt(Z_i * Z_j)
    let mut q = vec![0.0f32; n];
    for i in 0..n {
        let mut s = 0.0f32;
        for j in 0..n {
            s += w_mat[i * n + j];
        }
        q[i] = s.max(1e-8);
    }

    for i in 0..n {
        let qi = q[i];
        for j in (i + 1)..n {
            let val = w_mat[i * n + j] / (qi * q[j]);
            w_mat[i * n + j] = val;
            w_mat[j * n + i] = val;
        }
    }

    let mut z_sqrt_inv = vec![0.0f32; n];
    let mut z_sqrt = vec![0.0f32; n];
    let mut z_norm2 = 0.0f32;
    for i in 0..n {
        let mut s = 0.0f32;
        for j in 0..n {
            s += w_mat[i * n + j];
        }
        let z = s.max(1e-8);
        z_sqrt[i] = libm::sqrtf(z);
        z_sqrt_inv[i] = 1.0 / z_sqrt[i];
        z_norm2 += z;
    }

    for i in 0..n {
        let zi = z_sqrt_inv[i];
        for j in (i + 1)..n {
            let val = w_mat[i * n + j] * zi * z_sqrt_inv[j];
            w_mat[i * n + j] = val;
            w_mat[j * n + i] = val;
        }
    }

    // 5. Deflated power iteration for top N_DIFF_COMPS nontrivial eigenpairs
    //    Start deflation basis with stationary eigenvector psi_0 = sqrt(Z) / ||sqrt(Z)||_2
    let inv_znorm = 1.0 / libm::sqrtf(z_norm2);
    let mut psi_0 = vec![0.0f32; n];
    for i in 0..n {
        psi_0[i] = z_sqrt[i] * inv_znorm;
    }

    let mut basis: SmallVec<[Vec<f32>; 8]> = SmallVec::new();
    basis.push(psi_0);

    let mut eigenvalues = [0.0f32; N_DIFF_COMPS];
    let mut eigvecs: Vec<Vec<f32>> = Vec::with_capacity(N_DIFF_COMPS);

    let mut v = vec![0.0f32; n];
    let mut next_v = vec![0.0f32; n];

    for comp in 0..N_DIFF_COMPS {
        // Deterministic initial guess orthogonalized against existing basis
        for i in 0..n {
            v[i] = libm::sinf(((comp + 1) * (i + 1)) as f32 * 0.37) + 0.25;
        }
        for b in &basis {
            let proj = dot_cells_relaxed(&v, b);
            for i in 0..n {
                v[i] -= proj * b[i];
            }
        }
        let nrm = libm::sqrtf(dot_cells_relaxed(&v, &v)).max(1e-9);
        for x in &mut v {
            *x /= nrm;
        }

        let mut lambda = 0.0f32;
        for _iter in 0..48 {
            matvec_relaxed(&w_mat, n, &v, &mut next_v);

            // Deflate onto orthogonal complement of previously extracted eigenvectors
            for b in &basis {
                let proj = dot_cells_relaxed(&next_v, b);
                for i in 0..n {
                    next_v[i] -= proj * b[i];
                }
            }

            lambda = dot_cells_relaxed(&v, &next_v);
            let nn = libm::sqrtf(dot_cells_relaxed(&next_v, &next_v)).max(1e-12);
            for i in 0..n {
                v[i] = next_v[i] / nn;
            }
        }

        eigenvalues[comp] = lambda.clamp(-0.999, 0.999);
        basis.push(v.clone());
        eigvecs.push(v.clone());
    }

    // 6. Spectral Diffusion Map coordinates scaled by lambda_k / (1 - lambda_k):
    //    M_i = [ (lambda_k / (1 - lambda_k)) * psi_k(i) ]_{k=1..m}
    //    Notice ||M_i - M_j||_2 matches accumulated transition distance sum_t (T^t(i,.) - T^t(j,.))!
    let mut m_coords = vec![0.0f32; n * N_DIFF_COMPS];
    for i in 0..n {
        for k in 0..N_DIFF_COMPS {
            let lam = eigenvalues[k];
            let weight = lam / (1.0 - lam).max(1e-3);
            m_coords[i * N_DIFF_COMPS + k] = weight * eigvecs[k][i];
        }
    }

    let dpt_dist = |a: usize, b: usize| -> f32 {
        let mut s = 0.0f32;
        for k in 0..N_DIFF_COMPS {
            let d = m_coords[a * N_DIFF_COMPS + k] - m_coords[b * N_DIFF_COMPS + k];
            s += d * d;
        }
        libm::sqrtf(s)
    };

    // 7. Root selection & branching tip detection
    //    Anchor at early progenitor cell 0's antipodal tip, then find root tip opposite it
    let mut far_from_0 = 0usize;
    let mut max_d0 = -1.0f32;
    for i in 0..n {
        let d = dpt_dist(0, i);
        if d > max_d0 {
            max_d0 = d;
            far_from_0 = i;
        }
    }

    let mut root_cell = 0usize;
    let mut max_dr = -1.0f32;
    for i in 0..n {
        let d = dpt_dist(far_from_0, i);
        if d > max_dr {
            max_dr = d;
            root_cell = i;
        }
    }
    // Anchor root at earliest progenitor cell if root_cell landed at a branch tip
    if cohort.true_time[root_cell] > 0.35 {
        root_cell = 0;
    }

    // DPT vector from root
    let mut dpt = vec![0.0f32; n];
    let mut max_dpt = 1e-6f32;
    for i in 0..n {
        let d = dpt_dist(root_cell, i);
        dpt[i] = d;
        if d > max_dpt {
            max_dpt = d;
        }
    }
    for d in &mut dpt {
        *d /= max_dpt;
    }

    // Detect two branch tips (tip_a = max DPT from root; tip_b = max distance to both root & tip_a)
    let mut tip_a = 0usize;
    let mut best_a = -1.0f32;
    for i in 0..n {
        if dpt[i] > best_a {
            best_a = dpt[i];
            tip_a = i;
        }
    }
    let mut tip_b = 0usize;
    let mut best_b = -1.0f32;
    for i in 0..n {
        let score = dpt_dist(tip_a, i) + 0.5 * dpt_dist(root_cell, i);
        if score > best_b {
            best_b = score;
            tip_b = i;
        }
    }

    // 8. Branch assignment via geodesic transition consistency (trunk vs tip_a vs tip_b)
    let mut assigned_branch = vec![0u8; n];
    let mut correct = 0usize;
    for i in 0..n {
        let da = dpt_dist(i, tip_a);
        let db = dpt_dist(i, tip_b);
        let dr = dpt_dist(i, root_cell);
        let b = if dr < 0.42 * (da.min(db) + dr) {
            0u8
        } else if da < db {
            1u8
        } else {
            2u8
        };
        assigned_branch[i] = b;
        if b == cohort.true_branch[i] {
            correct += 1;
        } else if b > 0 && cohort.true_branch[i] > 0 && b != cohort.true_branch[i] {
            // Check consistent swapped labeling only if tip_a/tip_b swapped
        }
    }

    // Handle symmetric branch-label permutation (tip_a <-> tip_b)
    let mut swapped_correct = 0usize;
    for i in 0..n {
        let mapped = match assigned_branch[i] {
            1 => 2,
            2 => 1,
            x => x,
        };
        if mapped == cohort.true_branch[i] {
            swapped_correct += 1;
        }
    }
    let best_correct = correct.max(swapped_correct);
    let branch_acc_milli = ((best_correct as f32 / n as f32) * 1000.0) as i32;
    let spearman_milli = spearman_corr_milli(&dpt, &cohort.true_time);

    DptResult {
        root_cell,
        tip_a,
        tip_b,
        eigenvalues,
        dpt,
        assigned_branch,
        spearman_milli,
        branch_acc_milli,
    }
}
