module pcg;
import csr_ic0;

struct PcgResult
{
    int iterations;
    double init_res;
    double final_res;
    double rel_res;
}

struct PcgWorkspace
{
    double[csr_ic0::MAT_N] r;
    double[csr_ic0::MAT_N] z;
    double[csr_ic0::MAT_N] p;
    double[csr_ic0::MAT_N] ap;
}

fn double vec_dot_simd(double* a, double* b, int n)
{
    double[<2>] acc = { 0.0, 0.0 };
    int i = 0;
    for (; i + 2 <= n; i += 2)
    {
        double[<2>] va = { a[i], a[i + 1] };
        double[<2>] vb = { b[i], b[i + 1] };
        acc += va * vb;
    }
    double sum = acc[0] + acc[1];
    if (i < n) sum += a[i] * b[i];
    return sum;
}

fn void vec_axpy_simd(double* y, double alpha, double* x, int n)
{
    double[<2>] va = { alpha, alpha };
    int i = 0;
    for (; i + 2 <= n; i += 2)
    {
        double[<2>] vy = { y[i], y[i + 1] };
        double[<2>] vx = { x[i], x[i + 1] };
        double[<2>] res = vy + va * vx;
        y[i] = res[0];
        y[i + 1] = res[1];
    }
    if (i < n) y[i] += alpha * x[i];
}

fn void vec_xpay_simd(double* y, double beta, double* x, int n)
{
    double[<2>] vb = { beta, beta };
    int i = 0;
    for (; i + 2 <= n; i += 2)
    {
        double[<2>] vy = { y[i], y[i + 1] };
        double[<2>] vx = { x[i], x[i + 1] };
        double[<2>] res = vx + vb * vy;
        y[i] = res[0];
        y[i + 1] = res[1];
    }
    if (i < n) y[i] = x[i] + beta * y[i];
}

fn void csr_matvec_simd(csr_ic0::CsrSpdMatrix* mat, double* x, double* y)
{
    int n = mat.n;
    for (int i = 0; i < n; i++)
    {
        int k = mat.row_ptr[i];
        int end = mat.row_ptr[i + 1];
        double[<2>] acc = { 0.0, 0.0 };
        for (; k + 2 <= end; k += 2)
        {
            double[<2>] va = { mat.val[k], mat.val[k + 1] };
            double[<2>] vx = { x[mat.col_idx[k]], x[mat.col_idx[k + 1]] };
            acc += va * vx;
        }
        double sum = acc[0] + acc[1];
        if (k < end) sum += mat.val[k] * x[mat.col_idx[k]];
        y[i] = sum;
    }
}

fn PcgResult solve_pcg(csr_ic0::CsrSpdMatrix* mat, double* b, double* x, PcgWorkspace* ws, bool use_ic0, int max_iters, double tol)
{
    PcgResult res;
    int n = mat.n;

    for (int i = 0; i < n; i++)
    {
        x[i] = 0.0;
        ws.r[i] = b[i];
    }

    double b_norm = csr_ic0::sqrt_pure(vec_dot_simd(&b[0], &b[0], n));
    if (b_norm < 1e-30) b_norm = 1.0;
    res.init_res = b_norm;

    if (use_ic0)
    {
        csr_ic0::ic0_solve(mat, &ws.r[0], &ws.z[0]);
    }
    else
    {
        for (int i = 0; i < n; i++) ws.z[i] = ws.r[i];
    }
    for (int i = 0; i < n; i++) ws.p[i] = ws.z[i];

    double rz_old = vec_dot_simd(&ws.r[0], &ws.z[0], n);
    int it = 0;

    for (; it < max_iters; it++)
    {
        csr_matvec_simd(mat, &ws.p[0], &ws.ap[0]);
        double pAp = vec_dot_simd(&ws.p[0], &ws.ap[0], n);
        if (pAp <= 1e-30) break;

        double alpha = rz_old / pAp;
        vec_axpy_simd(x, alpha, &ws.p[0], n);
        vec_axpy_simd(&ws.r[0], -alpha, &ws.ap[0], n);

        double r_norm = csr_ic0::sqrt_pure(vec_dot_simd(&ws.r[0], &ws.r[0], n));
        if (r_norm / b_norm <= tol)
        {
            it += 1;
            break;
        }

        if (use_ic0)
        {
            csr_ic0::ic0_solve(mat, &ws.r[0], &ws.z[0]);
        }
        else
        {
            for (int i = 0; i < n; i++) ws.z[i] = ws.r[i];
        }
        double rz_new = vec_dot_simd(&ws.r[0], &ws.z[0], n);
        double beta = (rz_old != 0.0) ? (rz_new / rz_old) : 0.0;
        vec_xpay_simd(&ws.p[0], beta, &ws.z[0], n);
        rz_old = rz_new;
    }

    // Recompute true residual ||b - A*x||_2
    csr_matvec_simd(mat, x, &ws.ap[0]);
    double err2 = 0.0;
    for (int i = 0; i < n; i++)
    {
        double d = b[i] - ws.ap[i];
        err2 += d * d;
    }
    res.iterations = it;
    res.final_res = csr_ic0::sqrt_pure(err2);
    res.rel_res = res.final_res / b_norm;
    return res;
}
