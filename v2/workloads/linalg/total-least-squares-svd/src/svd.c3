module svd;
import math_wasm;

const int MAX_ROWS = 96;
const int MAX_COLS = 24;

struct SvdWorkspace
{
    double[MAX_ROWS * MAX_COLS] u; /* column-major with stride MAX_ROWS (even: 96) */
    double[MAX_COLS * MAX_COLS] v; /* column-major with stride MAX_COLS (even: 24) */
    double[MAX_COLS] sigma;
    int m;
    int n;
}

fn void col_gram3_simd(double* p, double* q, int len, double* app_out, double* aqq_out, double* apq_out)
{
    double[<2>] acc_pp = { 0.0, 0.0 };
    double[<2>] acc_qq = { 0.0, 0.0 };
    double[<2>] acc_pq = { 0.0, 0.0 };

    int i = 0;
    while (i + 2 <= len)
    {
        double[<2>] vp = { p[i], p[i + 1] };
        double[<2>] vq = { q[i], q[i + 1] };
        acc_pp += vp * vp;
        acc_qq += vq * vq;
        acc_pq += vp * vq;
        i += 2;
    }

    double spp = acc_pp[0] + acc_pp[1];
    double sqq = acc_qq[0] + acc_qq[1];
    double spq = acc_pq[0] + acc_pq[1];
    while (i < len)
    {
        double xp = p[i];
        double xq = q[i];
        spp += xp * xp;
        sqq += xq * xq;
        spq += xp * xq;
        i += 1;
    }

    *app_out = spp;
    *aqq_out = sqq;
    *apq_out = spq;
}

fn void apply_rot_simd(double* p, double* q, int len, double c, double s)
{
    double[<2>] vc = { c, c };
    double[<2>] vs = { s, s };
    int i = 0;
    while (i + 2 <= len)
    {
        double[<2>] vp = { p[i], p[i + 1] };
        double[<2>] vq = { q[i], q[i + 1] };
        double[<2>] np = vc * vp - vs * vq;
        double[<2>] nq = vs * vp + vc * vq;
        p[i]     = np[0];
        p[i + 1] = np[1];
        q[i]     = nq[0];
        q[i + 1] = nq[1];
        i += 2;
    }
    while (i < len)
    {
        double xp = p[i];
        double xq = q[i];
        p[i] = c * xp - s * xq;
        q[i] = s * xp + c * xq;
        i += 1;
    }
}

fn double col_norm_simd(double* p, int len)
{
    double[<2>] acc = { 0.0, 0.0 };
    int i = 0;
    while (i + 2 <= len)
    {
        double[<2>] vp = { p[i], p[i + 1] };
        acc += vp * vp;
        i += 2;
    }
    double sum = acc[0] + acc[1];
    while (i < len)
    {
        sum += p[i] * p[i];
        i += 1;
    }
    return math_wasm::sqrt_pure(sum);
}

fn void swap_cols(double* mat, int ld, int len, int c1, int c2)
{
    if (c1 == c2) return;
    double* p = &mat[c1 * ld];
    double* q = &mat[c2 * ld];
    for (int i = 0; i < len; i++)
    {
        double tmp = p[i];
        p[i] = q[i];
        q[i] = tmp;
    }
}

/// Computes thin SVD of ws.u[0..m, 0..n] (column-major, ld = MAX_ROWS) in place.
/// Upon return, sigma[0..n] are sorted descending, u holds normalized left singular vectors,
/// and v holds right singular vectors (column-major, ld = MAX_COLS).
fn void jacobi_svd(SvdWorkspace* ws, int max_sweeps, double tol)
{
    int m = ws.m;
    int n = ws.n;

    for (int j = 0; j < n; j++)
    {
        for (int i = 0; i < n; i++)
        {
            ws.v[j * MAX_COLS + i] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int sweep = 0; sweep < max_sweeps; sweep++)
    {
        bool converged = true;
        for (int p = 0; p + 1 < n; p++)
        {
            for (int q = p + 1; q < n; q++)
            {
                double app, aqq, apq;
                col_gram3_simd(&ws.u[p * MAX_ROWS], &ws.u[q * MAX_ROWS], m, &app, &aqq, &apq);
                double denom_sq = app * aqq;
                if (denom_sq <= 1e-300) continue;

                if (math_wasm::fabs_pure(apq) > tol * math_wasm::sqrt_pure(denom_sq))
                {
                    converged = false;
                    double tau = (aqq - app) / (2.0 * apq);
                    double t = (tau >= 0.0)
                        ? (1.0 / (tau + math_wasm::sqrt_pure(1.0 + tau * tau)))
                        : (-1.0 / (-tau + math_wasm::sqrt_pure(1.0 + tau * tau)));
                    double c = 1.0 / math_wasm::sqrt_pure(1.0 + t * t);
                    double s = t * c;

                    apply_rot_simd(&ws.u[p * MAX_ROWS], &ws.u[q * MAX_ROWS], m, c, s);
                    apply_rot_simd(&ws.v[p * MAX_COLS], &ws.v[q * MAX_COLS], n, c, s);
                }
            }
        }
        if (converged) break;
    }

    for (int j = 0; j < n; j++)
    {
        double s = col_norm_simd(&ws.u[j * MAX_ROWS], m);
        ws.sigma[j] = s;
        if (s > 1e-15)
        {
            double inv_s = 1.0 / s;
            for (int i = 0; i < m; i++)
            {
                ws.u[j * MAX_ROWS + i] *= inv_s;
            }
        }
    }

    // Sort singular values descending
    for (int i = 0; i < n; i++)
    {
        int best = i;
        for (int j = i + 1; j < n; j++)
        {
            if (ws.sigma[j] > ws.sigma[best]) best = j;
        }
        if (best != i)
        {
            double ts = ws.sigma[i];
            ws.sigma[i] = ws.sigma[best];
            ws.sigma[best] = ts;
            swap_cols(&ws.u[0], MAX_ROWS, m, i, best);
            swap_cols(&ws.v[0], MAX_COLS, n, i, best);
        }
    }
}
