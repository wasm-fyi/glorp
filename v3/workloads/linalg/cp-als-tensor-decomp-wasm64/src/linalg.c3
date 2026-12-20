module linalg;
import tensor;

// Compute Gram matrix G = M^T * M (R x R) using SIMD128
fn void compute_gram_simd(double* mat, int rows, int rank, double* gram)
{
    for (int r1 = 0; r1 < rank; r1++)
    {
        for (int r2 = r1; r2 < rank; r2++)
        {
            gram[r1 * rank + r2] = 0.0;
        }
    }

    for (int row = 0; row < rows; row++)
    {
        double* rp = mat + row * rank;
        for (int r1 = 0; r1 < rank; r1++)
        {
            double a = rp[r1];
            double[<2>] va = { a, a };
            int r2 = r1;
            for (; r2 + 2 <= rank; r2 += 2)
            {
                double[<2>] vb = { rp[r2], rp[r2 + 1] };
                double[<2>] vg = { gram[r1 * rank + r2], gram[r1 * rank + r2 + 1] };
                double[<2>] res = vg + va * vb;
                gram[r1 * rank + r2] = res[0];
                gram[r1 * rank + r2 + 1] = res[1];
            }
            if (r2 < rank)
            {
                gram[r1 * rank + r2] += a * rp[r2];
            }
        }
    }

    for (int r1 = 0; r1 < rank; r1++)
    {
        for (int r2 = 0; r2 < r1; r2++)
        {
            gram[r1 * rank + r2] = gram[r2 * rank + r1];
        }
    }
}

// Compute Khatri-Rao product Z = U (*) V where Z[(p*q_rows + q)*R + r] = U[p*R + r] * V[q*R + r]
fn void khatri_rao_simd(double* mat_u, int u_rows, double* mat_v, int v_rows, int rank, double* kr_out)
{
    for (int p = 0; p < u_rows; p++)
    {
        double* pu = mat_u + p * rank;
        for (int q = 0; q < v_rows; q++)
        {
            double* pv = mat_v + q * rank;
            double* dst = kr_out + (p * v_rows + q) * rank;
            int r = 0;
            for (; r + 2 <= rank; r += 2)
            {
                double[<2>] vu = { pu[r], pu[r + 1] };
                double[<2>] vv = { pv[r], pv[r + 1] };
                double[<2>] prod = vu * vv;
                dst[r] = prod[0];
                dst[r + 1] = prod[1];
            }
            if (r < rank)
            {
                dst[r] = pu[r] * pv[r];
            }
        }
    }
}

// Cholesky L * L^T factorization of symmetric R x R matrix
fn bool cholesky_factor(double* mat, int rank, double* chol_l)
{
    for (int i = 0; i < rank * rank; i++) chol_l[i] = 0.0;

    for (int i = 0; i < rank; i++)
    {
        for (int j = 0; j < i; j++)
        {
            double s = mat[i * rank + j];
            for (int k = 0; k < j; k++)
            {
                s -= chol_l[i * rank + k] * chol_l[j * rank + k];
            }
            chol_l[i * rank + j] = s / chol_l[j * rank + j];
        }
        double d = mat[i * rank + i];
        for (int k = 0; k < i; k++)
        {
            double v = chol_l[i * rank + k];
            d -= v * v;
        }
        if (!(d > 1e-14)) d = 1e-14;
        chol_l[i * rank + i] = tensor::sqrt_pure(d);
    }
    return true;
}

// Solve X * G = M where G = L * L^T (symmetric R x R), X and M are (rows x R), in-place on rhs_out
fn void cholesky_solve_rows(double* chol_l, int rank, double* rhs_out, int rows)
{
    for (int row = 0; row < rows; row++)
    {
        double* x = rhs_out + row * rank;
        // Forward: L * y = x
        for (int i = 0; i < rank; i++)
        {
            double s = x[i];
            for (int k = 0; k < i; k++) s -= chol_l[i * rank + k] * x[k];
            x[i] = s / chol_l[i * rank + i];
        }
        // Backward: L^T * x = y
        for (int i = rank - 1; i >= 0; i--)
        {
            double s = x[i];
            for (int k = i + 1; k < rank; k++) s -= chol_l[k * rank + i] * x[k];
            x[i] = s / chol_l[i * rank + i];
        }
    }
}

// Column-normalize factor matrix (rows x R) into lambda[0..R-1]
fn void normalize_columns(double* mat, int rows, int rank, double* lambda)
{
    for (int r = 0; r < rank; r++)
    {
        double s2 = 0.0;
        for (int row = 0; row < rows; row++)
        {
            double v = mat[row * rank + r];
            s2 += v * v;
        }
        double norm = tensor::sqrt_pure(s2);
        if (norm < 1e-15) norm = 1.0;
        lambda[r] = norm;
        double inv = 1.0 / norm;
        for (int row = 0; row < rows; row++)
        {
            mat[row * rank + r] *= inv;
        }
    }
}
