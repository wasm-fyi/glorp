module cp_als;
import tensor;
import linalg;

struct CpResult
{
    int sweeps;
    double rel_error;
    double fit;
}

fn void mttkrp_mode0_simd(tensor::Tensor3D* t, double* kr_bc, int rank, double* out_a)
{
    int dim_i = t.dim_i;
    int jk_len = t.dim_j * t.dim_k;

    for (int i = 0; i < dim_i; i++)
    {
        double* dst = out_a + i * rank;
        for (int r = 0; r < rank; r++) dst[r] = 0.0;
        double* slice = &t.data[i * jk_len];

        for (int jk = 0; jk < jk_len; jk++)
        {
            double xval = slice[jk];
            double[<2>] vx = { xval, xval };
            double* kz = kr_bc + jk * rank;
            int r = 0;
            for (; r + 2 <= rank; r += 2)
            {
                double[<2>] vz = { kz[r], kz[r + 1] };
                double[<2>] vd = { dst[r], dst[r + 1] };
                double[<2>] sum = vd + vx * vz;
                dst[r] = sum[0];
                dst[r + 1] = sum[1];
            }
            if (r < rank) dst[r] += xval * kz[r];
        }
    }
}

fn void mttkrp_mode1_simd(tensor::Tensor3D* t, double* kr_ac, int rank, double* out_b)
{
    int dim_i = t.dim_i;
    int dim_j = t.dim_j;
    int dim_k = t.dim_k;

    for (int x = 0; x < dim_j * rank; x++) out_b[x] = 0.0;

    for (int i = 0; i < dim_i; i++)
    {
        for (int j = 0; j < dim_j; j++)
        {
            double* dst = out_b + j * rank;
            double* fiber = &t.data[(i * dim_j + j) * dim_k];
            for (int k = 0; k < dim_k; k++)
            {
                double xval = fiber[k];
                double[<2>] vx = { xval, xval };
                double* kz = kr_ac + (i * dim_k + k) * rank;
                int r = 0;
                for (; r + 2 <= rank; r += 2)
                {
                    double[<2>] vz = { kz[r], kz[r + 1] };
                    double[<2>] vd = { dst[r], dst[r + 1] };
                    double[<2>] sum = vd + vx * vz;
                    dst[r] = sum[0];
                    dst[r + 1] = sum[1];
                }
                if (r < rank) dst[r] += xval * kz[r];
            }
        }
    }
}

fn void mttkrp_mode2_simd(tensor::Tensor3D* t, double* kr_ab, int rank, double* out_c)
{
    int ij_len = t.dim_i * t.dim_j;
    int dim_k = t.dim_k;

    for (int x = 0; x < dim_k * rank; x++) out_c[x] = 0.0;

    for (int ij = 0; ij < ij_len; ij++)
    {
        double* kz = kr_ab + ij * rank;
        double* fiber = &t.data[ij * dim_k];
        for (int k = 0; k < dim_k; k++)
        {
            double xval = fiber[k];
            double[<2>] vx = { xval, xval };
            double* dst = out_c + k * rank;
            int r = 0;
            for (; r + 2 <= rank; r += 2)
            {
                double[<2>] vz = { kz[r], kz[r + 1] };
                double[<2>] vd = { dst[r], dst[r + 1] };
                double[<2>] sum = vd + vx * vz;
                dst[r] = sum[0];
                dst[r + 1] = sum[1];
            }
            if (r < rank) dst[r] += xval * kz[r];
        }
    }
}

fn void gram_schmidt_cols(double* mat, int rows, int rank)
{
    for (int r = 0; r < rank; r++)
    {
        for (int p = 0; p < r; p++)
        {
            double dot = 0.0;
            for (int row = 0; row < rows; row++)
            {
                dot += mat[row * rank + r] * mat[row * rank + p];
            }
            for (int row = 0; row < rows; row++)
            {
                mat[row * rank + r] -= dot * mat[row * rank + p];
            }
        }
        double n2 = 0.0;
        for (int row = 0; row < rows; row++)
        {
            double v = mat[row * rank + r];
            n2 += v * v;
        }
        double norm = tensor::sqrt_pure(n2);
        if (norm > 1e-14)
        {
            double inv = 1.0 / norm;
            for (int row = 0; row < rows; row++) mat[row * rank + r] *= inv;
        }
    }
}

fn void init_factors_hosvd(tensor::Tensor3D* t, tensor::CpFactors* f, int rank)
{
    f.dim_i = t.dim_i;
    f.dim_j = t.dim_j;
    f.dim_k = t.dim_k;
    f.rank = rank;

    int dim_i = t.dim_i;
    int dim_j = t.dim_j;
    int dim_k = t.dim_k;

    double[tensor::MAX_I * tensor::MAX_J] tmp_ij;
    double[tensor::MAX_I * tensor::MAX_K] tmp_ik;
    double[tensor::MAX_J * tensor::MAX_K] tmp_jk;

    for (int r = 0; r < rank; r++) f.lambda[r] = 1.0;

    // Seed with deterministic orthonormalized basis
    for (int i = 0; i < dim_i; i++)
    {
        for (int r = 0; r < rank; r++)
        {
            f.mat_a[i * rank + r] = tensor::sin_pure(0.37 * (double)(i + 1) * (double)(r + 1) + 0.19 * (double)r);
        }
    }
    for (int j = 0; j < dim_j; j++)
    {
        for (int r = 0; r < rank; r++)
        {
            f.mat_b[j * rank + r] = tensor::cos_pure(0.41 * (double)(j + 1) * (double)(r + 1) - 0.13 * (double)r);
        }
    }
    for (int k = 0; k < dim_k; k++)
    {
        for (int r = 0; r < rank; r++)
        {
            f.mat_c[k * rank + r] = tensor::sin_pure(0.43 * (double)(k + 2) * (double)(r + 1) + 0.29 * (double)r);
        }
    }
    gram_schmidt_cols(&f.mat_a[0], dim_i, rank);
    gram_schmidt_cols(&f.mat_b[0], dim_j, rank);
    gram_schmidt_cols(&f.mat_c[0], dim_k, rank);

    // 4 steps of HOSVD subspace iteration per mode: Q <- orth(X_(m) * X_(m)^T * Q)
    int jk_len = dim_j * dim_k;
    for (int it = 0; it < 4; it++)
    {
        // Mode 0: Y = X_(0)^T * A (jk_len x rank), A_new = X_(0) * Y
        for (int r = 0; r < rank; r++)
        {
            for (int jk = 0; jk < jk_len; jk++)
            {
                double s = 0.0;
                for (int i = 0; i < dim_i; i++) s += t.data[i * jk_len + jk] * f.mat_a[i * rank + r];
                tmp_jk[jk] = s;
            }
            for (int i = 0; i < dim_i; i++)
            {
                double s = 0.0;
                for (int jk = 0; jk < jk_len; jk++) s += t.data[i * jk_len + jk] * tmp_jk[jk];
                f.mat_a[i * rank + r] = s;
            }
        }
        gram_schmidt_cols(&f.mat_a[0], dim_i, rank);

        // Mode 1: B <- orth(X_(1) * X_(1)^T * B)
        for (int r = 0; r < rank; r++)
        {
            for (int i = 0; i < dim_i; i++)
            {
                for (int k = 0; k < dim_k; k++)
                {
                    double s = 0.0;
                    for (int j = 0; j < dim_j; j++)
                    {
                        s += t.data[(i * dim_j + j) * dim_k + k] * f.mat_b[j * rank + r];
                    }
                    tmp_ik[i * dim_k + k] = s;
                }
            }
            for (int j = 0; j < dim_j; j++)
            {
                double s = 0.0;
                for (int i = 0; i < dim_i; i++)
                {
                    for (int k = 0; k < dim_k; k++)
                    {
                        s += t.data[(i * dim_j + j) * dim_k + k] * tmp_ik[i * dim_k + k];
                    }
                }
                f.mat_b[j * rank + r] = s;
            }
        }
        gram_schmidt_cols(&f.mat_b[0], dim_j, rank);

        // Mode 2: C <- orth(X_(2) * X_(2)^T * C)
        for (int r = 0; r < rank; r++)
        {
            for (int ij = 0; ij < dim_i * dim_j; ij++)
            {
                double s = 0.0;
                for (int k = 0; k < dim_k; k++) s += t.data[ij * dim_k + k] * f.mat_c[k * rank + r];
                tmp_ij[ij] = s;
            }
            for (int k = 0; k < dim_k; k++)
            {
                double s = 0.0;
                for (int ij = 0; ij < dim_i * dim_j; ij++) s += t.data[ij * dim_k + k] * tmp_ij[ij];
                f.mat_c[k * rank + r] = s;
            }
        }
        gram_schmidt_cols(&f.mat_c[0], dim_k, rank);
    }
}

fn double compute_reconstruction_rel_err(tensor::Tensor3D* t, tensor::CpFactors* f)
{
    int dim_i = t.dim_i;
    int dim_j = t.dim_j;
    int dim_k = t.dim_k;
    int rank = f.rank;
    double err2 = 0.0;

    for (int i = 0; i < dim_i; i++)
    {
        for (int j = 0; j < dim_j; j++)
        {
            for (int k = 0; k < dim_k; k++)
            {
                double approx = 0.0;
                for (int r = 0; r < rank; r++)
                {
                    approx += f.lambda[r]
                            * f.mat_a[i * rank + r]
                            * f.mat_b[j * rank + r]
                            * f.mat_c[k * rank + r];
                }
                double diff = t.data[(i * dim_j + j) * dim_k + k] - approx;
                err2 += diff * diff;
            }
        }
    }
    return tensor::sqrt_pure(err2) / t.norm_f;
}

fn CpResult run_cp_als(tensor::Tensor3D* t, tensor::CpFactors* f, tensor::CpWorkspace* ws, int rank, int max_sweeps)
{
    CpResult res;
    init_factors_hosvd(t, f, rank);

    linalg::compute_gram_simd(&f.mat_b[0], f.dim_j, rank, &ws.gram_b[0]);
    linalg::compute_gram_simd(&f.mat_c[0], f.dim_k, rank, &ws.gram_c[0]);

    double prev_fit = -1.0;
    double t_norm2 = t.norm_f * t.norm_f;
    int sweep = 0;

    for (; sweep < max_sweeps; sweep++)
    {
        double reg = (sweep < 6) ? 1e-8 : 1e-11;

        // --- Mode 0: Update A ---
        linalg::khatri_rao_simd(&f.mat_b[0], f.dim_j, &f.mat_c[0], f.dim_k, rank, &ws.kr_buf[0]);
        mttkrp_mode0_simd(t, &ws.kr_buf[0], rank, &ws.mttkrp[0]);
        for (int r1 = 0; r1 < rank; r1++)
        {
            for (int r2 = 0; r2 < rank; r2++)
            {
                double v = ws.gram_b[r1 * rank + r2] * ws.gram_c[r1 * rank + r2];
                if (r1 == r2) v += reg;
                ws.normal_mat[r1 * rank + r2] = v;
            }
        }
        linalg::cholesky_factor(&ws.normal_mat[0], rank, &ws.chol_l[0]);
        linalg::cholesky_solve_rows(&ws.chol_l[0], rank, &ws.mttkrp[0], f.dim_i);
        for (int x = 0; x < f.dim_i * rank; x++) f.mat_a[x] = ws.mttkrp[x];
        linalg::normalize_columns(&f.mat_a[0], f.dim_i, rank, &f.lambda[0]);
        linalg::compute_gram_simd(&f.mat_a[0], f.dim_i, rank, &ws.gram_a[0]);

        // --- Mode 1: Update B ---
        linalg::khatri_rao_simd(&f.mat_a[0], f.dim_i, &f.mat_c[0], f.dim_k, rank, &ws.kr_buf[0]);
        mttkrp_mode1_simd(t, &ws.kr_buf[0], rank, &ws.mttkrp[0]);
        for (int r1 = 0; r1 < rank; r1++)
        {
            for (int r2 = 0; r2 < rank; r2++)
            {
                double v = ws.gram_a[r1 * rank + r2] * ws.gram_c[r1 * rank + r2];
                if (r1 == r2) v += reg;
                ws.normal_mat[r1 * rank + r2] = v;
            }
        }
        linalg::cholesky_factor(&ws.normal_mat[0], rank, &ws.chol_l[0]);
        linalg::cholesky_solve_rows(&ws.chol_l[0], rank, &ws.mttkrp[0], f.dim_j);
        for (int x = 0; x < f.dim_j * rank; x++) f.mat_b[x] = ws.mttkrp[x];
        linalg::normalize_columns(&f.mat_b[0], f.dim_j, rank, &f.lambda[0]);
        linalg::compute_gram_simd(&f.mat_b[0], f.dim_j, rank, &ws.gram_b[0]);

        // --- Mode 2: Update C ---
        linalg::khatri_rao_simd(&f.mat_a[0], f.dim_i, &f.mat_b[0], f.dim_j, rank, &ws.kr_buf[0]);
        mttkrp_mode2_simd(t, &ws.kr_buf[0], rank, &ws.mttkrp[0]);
        for (int r1 = 0; r1 < rank; r1++)
        {
            for (int r2 = 0; r2 < rank; r2++)
            {
                double v = ws.gram_a[r1 * rank + r2] * ws.gram_b[r1 * rank + r2];
                if (r1 == r2) v += reg;
                ws.normal_mat[r1 * rank + r2] = v;
            }
        }
        linalg::cholesky_factor(&ws.normal_mat[0], rank, &ws.chol_l[0]);
        // Save MTTKRP product before solving to compute fast inner product <X, X_hat>
        double[tensor::MAX_K * tensor::MAX_R] m2_copy;
        for (int x = 0; x < f.dim_k * rank; x++) m2_copy[x] = ws.mttkrp[x];
        linalg::cholesky_solve_rows(&ws.chol_l[0], rank, &ws.mttkrp[0], f.dim_k);
        for (int x = 0; x < f.dim_k * rank; x++) f.mat_c[x] = ws.mttkrp[x];
        linalg::normalize_columns(&f.mat_c[0], f.dim_k, rank, &f.lambda[0]);
        linalg::compute_gram_simd(&f.mat_c[0], f.dim_k, rank, &ws.gram_c[0]);

        // Fast fit check using <X, X_hat> = sum_{k, r} lambda[r] * C[k, r] * M2[k, r]
        // and ||X_hat||_F^2 = sum_{r1, r2} lambda[r1]*lambda[r2]*Ga[r1,r2]*Gb[r1,r2]*Gc[r1,r2]
        double inner = 0.0;
        for (int k = 0; k < f.dim_k; k++)
        {
            for (int r = 0; r < rank; r++)
            {
                inner += f.lambda[r] * f.mat_c[k * rank + r] * m2_copy[k * rank + r];
            }
        }
        double norm_hat2 = 0.0;
        for (int r1 = 0; r1 < rank; r1++)
        {
            for (int r2 = 0; r2 < rank; r2++)
            {
                norm_hat2 += f.lambda[r1] * f.lambda[r2]
                           * ws.gram_a[r1 * rank + r2]
                           * ws.gram_b[r1 * rank + r2]
                           * ws.gram_c[r1 * rank + r2];
            }
        }
        double resid2 = t_norm2 + norm_hat2 - 2.0 * inner;
        if (resid2 < 0.0) resid2 = 0.0;
        double fit = 1.0 - tensor::sqrt_pure(resid2) / t.norm_f;
        double delta = fit - prev_fit;
        if (delta < 0.0) delta = -delta;
        prev_fit = fit;
        if (sweep >= 12 && delta < 1e-7)
        {
            sweep += 1;
            break;
        }
    }

    res.sweeps = sweep;
    res.rel_error = compute_reconstruction_rel_err(t, f);
    res.fit = 1.0 - res.rel_error;
    return res;
}
