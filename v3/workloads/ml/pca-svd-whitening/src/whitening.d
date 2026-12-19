module whitening;

import types;

void centerAndComputeCovariance(
    const(double)* x,
    double* centered,
    double* mean,
    double* cov,
    size_t n,
    size_t dim
) {
    for (size_t d = 0; d < dim; d++) mean[d] = 0.0;
    for (size_t i = 0; i < n; i++) {
        for (size_t d = 0; d < dim; d++) {
            mean[d] += x[i * dim + d];
        }
    }
    double inv_n = 1.0 / cast(double)n;
    for (size_t d = 0; d < dim; d++) mean[d] *= inv_n;

    for (size_t i = 0; i < n; i++) {
        for (size_t d = 0; d < dim; d++) {
            centered[i * dim + d] = x[i * dim + d] - mean[d];
        }
    }

    // Build covariance via column-wise inner products: cov[i, j] = (1/(n-1)) sum_r centered[r, i] * centered[r, j]
    double inv_nm1 = 1.0 / cast(double)(n - 1);
    for (size_t i = 0; i < dim; i++) {
        for (size_t j = i; j < dim; j++) {
            double sum = 0.0;
            for (size_t r = 0; r < n; r++) {
                sum += centered[r * dim + i] * centered[r * dim + j];
            }
            double c_ij = sum * inv_nm1;
            cov[i * dim + j] = c_ij;
            cov[j * dim + i] = c_ij;
        }
    }
}

void computeExplainedVariance(
    const(double)* eigvals,
    double* explained_var,
    size_t dim,
    out double total_var,
    out double topk_cum_var
) {
    total_var = 0.0;
    for (size_t i = 0; i < dim; i++) {
        double ev = eigvals[i] > 0.0 ? eigvals[i] : 0.0;
        total_var += ev;
    }
    double denom = total_var > 1e-12 ? total_var : 1e-12;
    topk_cum_var = 0.0;
    for (size_t i = 0; i < dim; i++) {
        double ratio = (eigvals[i] > 0.0 ? eigvals[i] : 0.0) / denom;
        explained_var[i] = ratio;
        if (i < TOP_K) topk_cum_var += ratio;
    }
}

double projectTopKPca(
    const(double)* centered,
    const(double)* eigvecs,
    double* eigvecs_t,
    double* pca_proj,
    size_t n,
    size_t dim,
    size_t k
) {
    for (size_t c = 0; c < dim; c++) {
        for (size_t r = 0; r < dim; r++) {
            eigvecs_t[c * dim + r] = eigvecs[r * dim + c];
        }
    }

    for (size_t s = 0; s < n; s++) {
        const(double)* row = &centered[s * dim];
        for (size_t j = 0; j < k; j++) {
            pca_proj[s * k + j] = rt_dot_f64(row, &eigvecs_t[j * dim], dim);
        }
    }

    // Compute Frobenius reconstruction error ||X_c - Z_k * V_k^T||_F
    double err_sq = 0.0;
    for (size_t s = 0; s < n; s++) {
        for (size_t d = 0; d < dim; d++) {
            double rec = 0.0;
            for (size_t j = 0; j < k; j++) {
                rec += pca_proj[s * k + j] * eigvecs[d * dim + j];
            }
            double diff = centered[s * dim + d] - rec;
            err_sq += diff * diff;
        }
    }
    return rt_sqrt(err_sq);
}

double applyZcaWhitening(
    const(double)* centered,
    const(double)* eigvecs,
    const(double)* eigvals,
    double* zca_mat,
    double* zca_out,
    double* post_cov,
    size_t n,
    size_t dim,
    double eps
) {
    // W_zca = V * diag((lambda_m + eps)^(-1/2)) * V^T
    double[FEAT_DIM] inv_sqrt_l;
    for (size_t m = 0; m < dim; m++) {
        double lv = eigvals[m] > 0.0 ? eigvals[m] : 0.0;
        inv_sqrt_l[m] = 1.0 / rt_sqrt(lv + eps);
    }

    for (size_t i = 0; i < dim; i++) {
        for (size_t j = i; j < dim; j++) {
            double sum = 0.0;
            for (size_t m = 0; m < dim; m++) {
                sum += eigvecs[i * dim + m] * inv_sqrt_l[m] * eigvecs[j * dim + m];
            }
            zca_mat[i * dim + j] = sum;
            zca_mat[j * dim + i] = sum;
        }
    }

    // Apply X_zca = X_c * W_zca (W_zca is symmetric so row i dot col j == row i dot row j)
    for (size_t s = 0; s < n; s++) {
        const(double)* row = &centered[s * dim];
        for (size_t j = 0; j < dim; j++) {
            zca_out[s * dim + j] = rt_dot_f64(row, &zca_mat[j * dim], dim);
        }
    }

    // Verify whitened covariance C_zca ≈ I: return ||C_zca - I||_F
    double inv_nm1 = 1.0 / cast(double)(n - 1);
    double id_err_sq = 0.0;
    for (size_t i = 0; i < dim; i++) {
        for (size_t j = i; j < dim; j++) {
            double sum = 0.0;
            for (size_t r = 0; r < n; r++) {
                sum += zca_out[r * dim + i] * zca_out[r * dim + j];
            }
            double c_ij = sum * inv_nm1;
            post_cov[i * dim + j] = c_ij;
            post_cov[j * dim + i] = c_ij;
            double target = (i == j) ? 1.0 : 0.0;
            double d = c_ij - target;
            id_err_sq += (i == j) ? (d * d) : (2.0 * d * d);
        }
    }
    return rt_sqrt(id_err_sq);
}
