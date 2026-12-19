module csr_ic0;

const int GRID_N = 36;
const int MAT_N = GRID_N * GRID_N; // 1296 DOFs
const int MAX_NNZ = 7000;
const int MAX_L_NNZ = 4500;

struct CsrSpdMatrix
{
    int n;
    int nnz;
    int[MAT_N + 1] row_ptr;
    int[MAX_NNZ] col_idx;
    double[MAX_NNZ] val;

    // Lower-triangular IC(0) factor (including diagonal as last entry of each row)
    int l_nnz;
    int[MAT_N + 1] l_row_ptr;
    int[MAX_L_NNZ] l_col_idx;
    double[MAX_L_NNZ] l_val;
}

fn double sqrt_pure(double x)
{
    if (x <= 0.0) return 0.0;
    double g = x;
    int shift = 0;
    while (g >= 2.0) { g *= 0.25; shift += 1; }
    while (g < 0.5)  { g *= 4.0; shift -= 1; }
    double y = 0.5 * (1.0 + g);
    for (int it = 0; it < 7; it++)
    {
        y = 0.5 * (y + g / y);
    }
    while (shift > 0) { y *= 2.0; shift -= 1; }
    while (shift < 0) { y *= 0.5; shift += 1; }
    return y;
}

fn double cos_pure(double x)
{
    const double PI = 3.14159265358979323846;
    const double TWO_PI = 6.28318530717958647692;
    const double INV_TWO_PI = 0.15915494309189533577;
    long turns = (long)(x * INV_TWO_PI);
    x -= (double)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > PI * 0.5) { x = PI - x; sign = -1.0; }
    else if (x < -PI * 0.5) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * (0.0000248015873015873 - x2 * 2.755731922398589e-7)))));
}

fn double sin_pure(double x) @inline
{
    return cos_pure(x - 1.5707963267948966);
}

// Assemble 2D heterogeneous anisotropic diffusion-reaction M-matrix on GRID_N x GRID_N interior grid
fn void assemble_pde_csr(CsrSpdMatrix* mat, double* rhs, double kx_scale, double ky_scale, double reaction)
{
    mat.n = MAT_N;
    int pos = 0;
    double h = 1.0 / (double)(GRID_N + 1);
    double inv_h2 = 1.0 / (h * h);

    for (int gy = 0; gy < GRID_N; gy++)
    {
        for (int gx = 0; gx < GRID_N; gx++)
        {
            int row = gy * GRID_N + gx;
            mat.row_ptr[row] = pos;

            double x = (double)(gx + 1) * h;
            double y = (double)(gy + 1) * h;

            // Face conductivities (harmonic-like smooth heterogeneity)
            double kx_w = kx_scale * (1.0 + 0.55 * sin_pure(6.283185307179586 * (x - 0.5 * h)) * cos_pure(3.141592653589793 * y));
            double kx_e = kx_scale * (1.0 + 0.55 * sin_pure(6.283185307179586 * (x + 0.5 * h)) * cos_pure(3.141592653589793 * y));
            double ky_s = ky_scale * (1.0 + 0.45 * cos_pure(6.283185307179586 * x) * sin_pure(6.283185307179586 * (y - 0.5 * h)));
            double ky_n = ky_scale * (1.0 + 0.45 * cos_pure(6.283185307179586 * x) * sin_pure(6.283185307179586 * (y + 0.5 * h)));

            double w_s = -ky_s * inv_h2;
            double w_w = -kx_w * inv_h2;
            double w_e = -kx_e * inv_h2;
            double w_n = -ky_n * inv_h2;
            double diag = (kx_w + kx_e + ky_s + ky_n) * inv_h2 + reaction;

            if (gy > 0)
            {
                mat.col_idx[pos] = row - GRID_N;
                mat.val[pos] = w_s;
                pos += 1;
            }
            if (gx > 0)
            {
                mat.col_idx[pos] = row - 1;
                mat.val[pos] = w_w;
                pos += 1;
            }
            mat.col_idx[pos] = row;
            mat.val[pos] = diag;
            pos += 1;
            if (gx + 1 < GRID_N)
            {
                mat.col_idx[pos] = row + 1;
                mat.val[pos] = w_e;
                pos += 1;
            }
            if (gy + 1 < GRID_N)
            {
                mat.col_idx[pos] = row + GRID_N;
                mat.val[pos] = w_n;
                pos += 1;
            }

            rhs[row] = sin_pure(3.141592653589793 * x) * sin_pure(6.283185307179586 * y)
                     + 0.4 * cos_pure(9.42477796076938 * x) * sin_pure(3.141592653589793 * y);
        }
    }
    mat.row_ptr[MAT_N] = pos;
    mat.nnz = pos;
}

// Incomplete Cholesky IC(0) factorization on lower triangle of mat
fn bool factor_ic0(CsrSpdMatrix* mat, double diag_shift)
{
    int n = mat.n;
    int l_pos = 0;

    for (int i = 0; i < n; i++)
    {
        mat.l_row_ptr[i] = l_pos;
        int start = mat.row_ptr[i];
        int end = mat.row_ptr[i + 1];
        for (int k = start; k < end; k++)
        {
            int j = mat.col_idx[k];
            if (j <= i)
            {
                mat.l_col_idx[l_pos] = j;
                mat.l_val[l_pos] = (j == i) ? (mat.val[k] * (1.0 + diag_shift)) : mat.val[k];
                l_pos += 1;
            }
        }
    }
    mat.l_row_ptr[n] = l_pos;
    mat.l_nnz = l_pos;

    for (int i = 0; i < n; i++)
    {
        int i_start = mat.l_row_ptr[i];
        int i_end = mat.l_row_ptr[i + 1];
        int diag_pos = i_end - 1;

        for (int k = i_start; k < diag_pos; k++)
        {
            int j = mat.l_col_idx[k];
            int j_start = mat.l_row_ptr[j];
            int j_diag = mat.l_row_ptr[j + 1] - 1;

            double sum = mat.l_val[k];
            int p = i_start;
            int q = j_start;
            while (p < k && q < j_diag)
            {
                int cp = mat.l_col_idx[p];
                int cq = mat.l_col_idx[q];
                if (cp == cq)
                {
                    sum -= mat.l_val[p] * mat.l_val[q];
                    p += 1;
                    q += 1;
                }
                else if (cp < cq)
                {
                    p += 1;
                }
                else
                {
                    q += 1;
                }
            }
            mat.l_val[k] = sum / mat.l_val[j_diag];
        }

        double d = mat.l_val[diag_pos];
        for (int k = i_start; k < diag_pos; k++)
        {
            double v = mat.l_val[k];
            d -= v * v;
        }
        if (!(d > 1e-12))
        {
            return false;
        }
        mat.l_val[diag_pos] = sqrt_pure(d);
    }
    return true;
}

// Forward + backward IC(0) solve: L * L^T * z = r
fn void ic0_solve(CsrSpdMatrix* mat, double* r, double* z)
{
    int n = mat.n;
    // Forward solve: L * y = r (stored in z)
    for (int i = 0; i < n; i++)
    {
        int start = mat.l_row_ptr[i];
        int diag_pos = mat.l_row_ptr[i + 1] - 1;
        double sum = r[i];
        for (int k = start; k < diag_pos; k++)
        {
            sum -= mat.l_val[k] * z[mat.l_col_idx[k]];
        }
        z[i] = sum / mat.l_val[diag_pos];
    }

    // Backward solve: L^T * z = y (column-oriented in-place update)
    for (int i = n - 1; i >= 0; i--)
    {
        int start = mat.l_row_ptr[i];
        int diag_pos = mat.l_row_ptr[i + 1] - 1;
        double zi = z[i] / mat.l_val[diag_pos];
        z[i] = zi;
        for (int k = start; k < diag_pos; k++)
        {
            z[mat.l_col_idx[k]] -= mat.l_val[k] * zi;
        }
    }
}
