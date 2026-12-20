module tls;
import math_wasm;
import svd;

const int MAX_N = 20;
const int MAX_D = 4;

struct TlsResult
{
    int n;
    int d;
    double[MAX_N * MAX_D] x_tls;   /* n x d column-major */
    double[MAX_N * MAX_D] x_ols;   /* n x d column-major for comparison */
    double pert_frob;              /* ||[dA | dB]||_F */
    double backward_err;           /* ||(A + dA)*X_TLS - (B + dB)||_F */
    double min_sigma;
}

/// Solves small dense linear system M * X = R (size d x d, R is n x d transposed: X * M = R)
/// Specifically computes X_TLS = -V12 * inv(V22) by solving V22^T * X_TLS^T = -V12^T via Gauss-Jordan.
fn void solve_small_right_div(double* v12, double* v22, int n, int d, double* x_out)
{
    // Copy V22 into aug[d x d] and compute inv(V22) via Gauss-Jordan with partial pivoting
    double[MAX_D * MAX_D] a;
    double[MAX_D * MAX_D] inv;
    for (int r = 0; r < d; r++)
    {
        for (int c = 0; c < d; c++)
        {
            a[r * MAX_D + c] = v22[c * svd::MAX_COLS + r];
            inv[r * MAX_D + c] = (r == c) ? 1.0 : 0.0;
        }
    }

    for (int col = 0; col < d; col++)
    {
        int piv = col;
        double best = math_wasm::fabs_pure(a[col * MAX_D + col]);
        for (int r = col + 1; r < d; r++)
        {
            double av = math_wasm::fabs_pure(a[r * MAX_D + col]);
            if (av > best) { best = av; piv = r; }
        }
        if (piv != col)
        {
            for (int c = 0; c < d; c++)
            {
                double ta = a[col * MAX_D + c]; a[col * MAX_D + c] = a[piv * MAX_D + c]; a[piv * MAX_D + c] = ta;
                double ti = inv[col * MAX_D + c]; inv[col * MAX_D + c] = inv[piv * MAX_D + c]; inv[piv * MAX_D + c] = ti;
            }
        }
        double diag = a[col * MAX_D + col];
        double inv_diag = (math_wasm::fabs_pure(diag) > 1e-14) ? (1.0 / diag) : 0.0;
        for (int c = 0; c < d; c++)
        {
            a[col * MAX_D + c] *= inv_diag;
            inv[col * MAX_D + c] *= inv_diag;
        }
        for (int r = 0; r < d; r++)
        {
            if (r == col) continue;
            double factor = a[r * MAX_D + col];
            for (int c = 0; c < d; c++)
            {
                a[r * MAX_D + c] -= factor * a[col * MAX_D + c];
                inv[r * MAX_D + c] -= factor * inv[col * MAX_D + c];
            }
        }
    }

    // X_TLS[i, j] = - sum_{k=0..d-1} V12[i, k] * inv(V22)[k, j]
    for (int j = 0; j < d; j++)
    {
        for (int i = 0; i < n; i++)
        {
            double sum = 0.0;
            for (int k = 0; k < d; k++)
            {
                double v12_ik = v12[k * svd::MAX_COLS + i];
                sum -= v12_ik * inv[k * MAX_D + j];
            }
            x_out[j * MAX_N + i] = sum;
        }
    }
}

/// Solves standard OLS (A^T * A) * X_OLS = A^T * B via Gauss-Jordan for comparison.
fn void solve_ols(double* a_mat, double* b_mat, int m, int n, int d, double* x_ols)
{
    double[MAX_N * MAX_N] ata;
    double[MAX_N * MAX_D] atb;
    for (int i = 0; i < n; i++)
    {
        for (int j = 0; j < n; j++)
        {
            double s = 0.0;
            for (int r = 0; r < m; r++) s += a_mat[i * svd::MAX_ROWS + r] * a_mat[j * svd::MAX_ROWS + r];
            ata[i * MAX_N + j] = s;
        }
        for (int j = 0; j < d; j++)
        {
            double s = 0.0;
            for (int r = 0; r < m; r++) s += a_mat[i * svd::MAX_ROWS + r] * b_mat[j * svd::MAX_ROWS + r];
            atb[i * MAX_D + j] = s;
        }
    }

    for (int col = 0; col < n; col++)
    {
        int piv = col;
        double best = math_wasm::fabs_pure(ata[col * MAX_N + col]);
        for (int r = col + 1; r < n; r++)
        {
            double av = math_wasm::fabs_pure(ata[r * MAX_N + col]);
            if (av > best) { best = av; piv = r; }
        }
        if (piv != col)
        {
            for (int c = 0; c < n; c++)
            {
                double t = ata[col * MAX_N + c]; ata[col * MAX_N + c] = ata[piv * MAX_N + c]; ata[piv * MAX_N + c] = t;
            }
            for (int c = 0; c < d; c++)
            {
                double t = atb[col * MAX_D + c]; atb[col * MAX_D + c] = atb[piv * MAX_D + c]; atb[piv * MAX_D + c] = t;
            }
        }
        double inv_diag = 1.0 / ata[col * MAX_N + col];
        for (int c = 0; c < n; c++) ata[col * MAX_N + c] *= inv_diag;
        for (int c = 0; c < d; c++) atb[col * MAX_D + c] *= inv_diag;
        for (int r = 0; r < n; r++)
        {
            if (r == col) continue;
            double f = ata[r * MAX_N + col];
            for (int c = 0; c < n; c++) ata[r * MAX_N + c] -= f * ata[col * MAX_N + c];
            for (int c = 0; c < d; c++) atb[r * MAX_D + c] -= f * atb[col * MAX_D + c];
        }
    }

    for (int j = 0; j < d; j++)
    {
        for (int i = 0; i < n; i++)
        {
            x_ols[j * MAX_N + i] = atb[i * MAX_D + j];
        }
    }
}

/// Golub-Van Loan Total Least Squares for augmented C = [A | B] (m x (n + d)).
fn void solve_golub_van_loan_tls(
    svd::SvdWorkspace* ws,
    double* a_orig,
    double* b_orig,
    int m,
    int n,
    int d,
    TlsResult* out
)
{
    out.n = n;
    out.d = d;
    int cols = n + d;

    // Copy [A | B] into ws.u
    for (int j = 0; j < n; j++)
    {
        for (int i = 0; i < m; i++) ws.u[j * svd::MAX_ROWS + i] = a_orig[j * svd::MAX_ROWS + i];
    }
    for (int j = 0; j < d; j++)
    {
        for (int i = 0; i < m; i++) ws.u[(n + j) * svd::MAX_ROWS + i] = b_orig[j * svd::MAX_ROWS + i];
    }

    ws.m = m;
    ws.n = cols;
    svd::jacobi_svd(ws, 24, 1e-13);

    out.min_sigma = ws.sigma[cols - 1];

    // Partition V_null = ws.v[:, n .. n+d] into V12 (top n rows) and V22 (bottom d rows)
    solve_small_right_div(&ws.v[n * svd::MAX_COLS], &ws.v[n * svd::MAX_COLS + n], n, d, &out.x_tls[0]);
    solve_ols(a_orig, b_orig, m, n, d, &out.x_ols[0]);

    // Compute minimal TLS perturbation [dA | dB] = - [A | B] * V_null * V_null^T
    // Note: in SVD of C, [A | B] * V_null = U_null * diag(sigma_null), so ||[dA | dB]||_F = sqrt(sum_{k=n..n+d-1} sigma_k^2).
    // Verify explicitly by computing [dA | dB] and backward error ||(A+dA)*X_TLS - (B+dB)||_F!
    double[svd::MAX_ROWS * MAX_D] c_vnull;
    for (int i = 0; i < m; i++)
    {
        for (int k = 0; k < d; k++)
        {
            double acc = 0.0;
            for (int c = 0; c < n; c++)
            {
                acc += a_orig[c * svd::MAX_ROWS + i] * ws.v[(n + k) * svd::MAX_COLS + c];
            }
            for (int c = 0; c < d; c++)
            {
                acc += b_orig[c * svd::MAX_ROWS + i] * ws.v[(n + k) * svd::MAX_COLS + (n + c)];
            }
            c_vnull[i * MAX_D + k] = acc;
        }
    }

    double pert_sq = 0.0;
    double bwd_sq = 0.0;
    for (int i = 0; i < m; i++)
    {
        double[MAX_N] a_row_pert;
        for (int c = 0; c < n; c++)
        {
            double da = 0.0;
            for (int k = 0; k < d; k++) da -= c_vnull[i * MAX_D + k] * ws.v[(n + k) * svd::MAX_COLS + c];
            pert_sq += da * da;
            a_row_pert[c] = a_orig[c * svd::MAX_ROWS + i] + da;
        }
        for (int j = 0; j < d; j++)
        {
            double db = 0.0;
            for (int k = 0; k < d; k++) db -= c_vnull[i * MAX_D + k] * ws.v[(n + k) * svd::MAX_COLS + (n + j)];
            pert_sq += db * db;
            double lhs = 0.0;
            for (int c = 0; c < n; c++) lhs += a_row_pert[c] * out.x_tls[j * MAX_N + c];
            double rhs = b_orig[j * svd::MAX_ROWS + i] + db;
            double diff = lhs - rhs;
            bwd_sq += diff * diff;
        }
    }

    out.pert_frob = math_wasm::sqrt_pure(pert_sq);
    out.backward_err = math_wasm::sqrt_pure(bwd_sq);
}
