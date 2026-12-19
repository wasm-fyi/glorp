use nalgebra::{Cholesky, DMatrix, SymmetricEigen};
use smallvec::SmallVec;

use crate::scatter::{dot_f32_relaxed, ScatterMatrices};

pub struct LdaModel {
    pub proj_rows: Vec<f32>, // [n_comp x dim], row-major for SIMD projection
    pub n_comp: usize,
    pub dim: usize,
    pub eigenvalues: SmallVec<[f64; 8]>,
    pub fisher_ratio: f64,
    pub proj_centroids: Vec<f32>, // [num_classes x n_comp]
}

pub fn fit_regularized_lda(
    scatter: &ScatterMatrices,
    dim: usize,
    num_classes: usize,
    shrinkage: f64,
    reg_eps: f64,
) -> LdaModel {
    let trace_sw: f64 = (0..dim).map(|i| scatter.sw[(i, i)]).sum();
    let iso_var = (trace_sw / (dim as f64)) * shrinkage + reg_eps;

    let mut sw_reg = &scatter.sw * (1.0 - shrinkage);
    for i in 0..dim {
        sw_reg[(i, i)] += iso_var;
    }

    // Solve generalized eigenproblem S_B w = lambda S_W_reg w via Cholesky whitening:
    // S_W_reg = L L^T  =>  (L^-1 S_B L^-T) u = lambda u, w = L^-T u
    let chol = Cholesky::new(sw_reg.clone()).expect("regularized S_W must be SPD");
    let l = chol.l();
    let l_inv = l.try_inverse().expect("Cholesky factor invertible");
    let whitened_sb = &l_inv * &scatter.sb * l_inv.transpose();
    // Symmetrize numerically before SymmetricEigen
    let sym_sb = (&whitened_sb + whitened_sb.transpose()) * 0.5;

    let eig = SymmetricEigen::new(sym_sb);

    // Sort eigenvalues descending
    let mut order: Vec<usize> = (0..dim).collect();
    order.sort_by(|&a, &b| {
        eig.eigenvalues[b]
            .partial_cmp(&eig.eigenvalues[a])
            .unwrap_or(core::cmp::Ordering::Equal)
    });

    let n_comp = num_classes.saturating_sub(1).min(dim);
    let mut eigenvalues = SmallVec::new();
    let mut w_mat = DMatrix::<f64>::zeros(dim, n_comp);
    let l_inv_t = l_inv.transpose();

    for (k, &eig_idx) in order.iter().take(n_comp).enumerate() {
        let lam = eig.eigenvalues[eig_idx].max(0.0);
        eigenvalues.push(lam);
        let u = eig.eigenvectors.column(eig_idx);
        let mut w = &l_inv_t * u;
        // Canonical sign convention for cross-platform bit-exactness
        let mut max_idx = 0usize;
        let mut max_abs = 0.0f64;
        for d in 0..dim {
            let av = libm::fabs(w[d]);
            if av > max_abs {
                max_abs = av;
                max_idx = d;
            }
        }
        if w[max_idx] < 0.0 {
            w = -w;
        }
        let norm = w.norm().max(1e-12);
        w /= norm;
        for d in 0..dim {
            w_mat[(d, k)] = w[d];
        }
    }

    // Fisher criterion J(W) = tr(W^T S_B W) / tr(W^T S_W_reg W)
    let sb_proj = w_mat.transpose() * &scatter.sb * &w_mat;
    let sw_proj = w_mat.transpose() * &sw_reg * &w_mat;
    let tr_sb: f64 = (0..n_comp).map(|i| sb_proj[(i, i)]).sum();
    let tr_sw: f64 = (0..n_comp).map(|i| sw_proj[(i, i)]).sum::<f64>().max(1e-12);
    let fisher_ratio = tr_sb / tr_sw;

    let mut proj_rows = vec![0.0f32; n_comp * dim];
    for k in 0..n_comp {
        for d in 0..dim {
            proj_rows[k * dim + d] = w_mat[(d, k)] as f32;
        }
    }

    // Project class centroids (centered by global mean) into LDA subspace
    let mut proj_centroids = vec![0.0f32; num_classes * n_comp];
    let mut centered = vec![0.0f32; dim];
    for c in 0..num_classes {
        for d in 0..dim {
            centered[d] = scatter.class_means[c * dim + d] - scatter.global_mean[d];
        }
        for k in 0..n_comp {
            let w_row = &proj_rows[k * dim..(k + 1) * dim];
            proj_centroids[c * n_comp + k] = dot_f32_relaxed(&centered, w_row);
        }
    }

    LdaModel {
        proj_rows,
        n_comp,
        dim,
        eigenvalues,
        fisher_ratio,
        proj_centroids,
    }
}

pub fn project_samples(
    model: &LdaModel,
    global_mean: &[f32],
    x: &[f32],
    n_samples: usize,
) -> Vec<f32> {
    let dim = model.dim;
    let n_comp = model.n_comp;
    let mut out = vec![0.0f32; n_samples * n_comp];
    let mut centered = vec![0.0f32; dim];
    for s in 0..n_samples {
        let row = &x[s * dim..(s + 1) * dim];
        for d in 0..dim {
            centered[d] = row[d] - global_mean[d];
        }
        for k in 0..n_comp {
            let w_row = &model.proj_rows[k * dim..(k + 1) * dim];
            out[s * n_comp + k] = dot_f32_relaxed(&centered, w_row);
        }
    }
    out
}

pub fn evaluate_nearest_centroid(
    proj_x: &[f32],
    y: &[usize],
    proj_centroids: &[f32],
    num_classes: usize,
    n_comp: usize,
) -> (usize, f64) {
    let mut correct = 0usize;
    let mut margin_sum = 0.0f64;

    for (i, &label) in y.iter().enumerate() {
        let z = &proj_x[i * n_comp..(i + 1) * n_comp];
        let mut best_c = 0usize;
        let mut best_d2 = f64::INFINITY;
        let mut second_d2 = f64::INFINITY;

        for c in 0..num_classes {
            let mu = &proj_centroids[c * n_comp..(c + 1) * n_comp];
            let mut d2 = 0.0f64;
            for k in 0..n_comp {
                let diff = (z[k] - mu[k]) as f64;
                d2 += diff * diff;
            }
            if d2 < best_d2 {
                second_d2 = best_d2;
                best_d2 = d2;
                best_c = c;
            } else if d2 < second_d2 {
                second_d2 = d2;
            }
        }
        if best_c == label {
            correct += 1;
        }
        margin_sum += libm::sqrt(second_d2.max(0.0)) - libm::sqrt(best_d2.max(0.0));
    }

    (correct, margin_sum / (y.len().max(1) as f64))
}
