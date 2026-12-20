module main;
import math_wasm;
import svd;
import tls;

svd::SvdWorkspace g_ws;
double[svd::MAX_ROWS * tls::MAX_N] g_a_orig;
double[svd::MAX_ROWS * tls::MAX_D] g_b_orig;
double[tls::MAX_N * tls::MAX_D] g_x_true;
tls::TlsResult g_res;

fn ulong fnv1a64_i64(ulong h, long v) @inline
{
    h ^= (ulong)v;
    return h * 1099511628211;
}

fn double box_muller_noise(ulong* rng, double sigma)
{
    double u1 = math_wasm::rng_uniform(rng);
    if (u1 < 1e-12) u1 = 1e-12;
    double u2 = math_wasm::rng_uniform(rng);
    return sigma * math_wasm::sqrt_pure(-2.0 * math_wasm::ln_pure(u1)) * math_wasm::cos_pure(6.28318530717958647692 * u2);
}

fn ulong run_tls_case(ulong h, int m, int n, int d, double noise_sigma, ulong seed)
{
    ulong rng = seed;

    // Synthesize true clean design matrix A_true and true parameter matrix X_true
    for (int j = 0; j < d; j++)
    {
        for (int i = 0; i < n; i++)
        {
            g_x_true[j * tls::MAX_N + i] = 0.85 * math_wasm::cos_pure((double)(i * 3 + j) * 0.61) - 0.35 * (double)(j + 1) / (double)(i + 1);
        }
    }

    for (int c = 0; c < n; c++)
    {
        for (int r = 0; r < m; r++)
        {
            double base = math_wasm::sin_pure((double)(r + 1) * 0.13 * (double)(c + 1))
                        + 0.45 * math_wasm::cos_pure((double)(r * 2 - c) * 0.19);
            g_a_orig[c * svd::MAX_ROWS + r] = base;
        }
    }

    // Compute clean B_true = A_true * X_true, then perturb BOTH A and B with EIV noise!
    for (int j = 0; j < d; j++)
    {
        for (int r = 0; r < m; r++)
        {
            double acc = 0.0;
            for (int c = 0; c < n; c++)
            {
                acc += g_a_orig[c * svd::MAX_ROWS + r] * g_x_true[j * tls::MAX_N + c];
            }
            g_b_orig[j * svd::MAX_ROWS + r] = acc + box_muller_noise(&rng, noise_sigma);
        }
    }
    for (int c = 0; c < n; c++)
    {
        for (int r = 0; r < m; r++)
        {
            g_a_orig[c * svd::MAX_ROWS + r] += box_muller_noise(&rng, noise_sigma);
        }
    }

    tls::solve_golub_van_loan_tls(&g_ws, &g_a_orig[0], &g_b_orig[0], m, n, d, &g_res);

    // Measure parameter recovery errors for TLS vs OLS
    double tls_err_sq = 0.0;
    double ols_err_sq = 0.0;
    for (int j = 0; j < d; j++)
    {
        for (int i = 0; i < n; i++)
        {
            double xt = g_x_true[j * tls::MAX_N + i];
            double dt = g_res.x_tls[j * tls::MAX_N + i] - xt;
            double dols = g_res.x_ols[j * tls::MAX_N + i] - xt;
            tls_err_sq += dt * dt;
            ols_err_sq += dols * dols;
            h = fnv1a64_i64(h, math_wasm::round_i64(g_res.x_tls[j * tls::MAX_N + i] * 1000000000.0));
        }
    }

    h = fnv1a64_i64(h, math_wasm::round_i64(g_res.min_sigma * 1e9));
    h = fnv1a64_i64(h, math_wasm::round_i64(g_res.pert_frob * 1e9));
    h = fnv1a64_i64(h, math_wasm::round_i64(g_res.backward_err * 1e12));
    h = fnv1a64_i64(h, math_wasm::round_i64(math_wasm::sqrt_pure(tls_err_sq) * 1e9));
    h = fnv1a64_i64(h, math_wasm::round_i64(math_wasm::sqrt_pure(ols_err_sq) * 1e9));
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    // Case 1: Single-RHS errors-in-variables calibration (64 x 12, d=1)
    h = run_tls_case(h, 64, 12, 1, 0.04, 0x715_2026_0001_AAAA);

    // Case 2: Multi-RHS system identification (56 x 10, d=3)
    h = run_tls_case(h, 56, 10, 3, 0.05, 0x715_2026_0002_BBBB);

    // Case 3: Overdetermined 2-output TLS (80 x 16, d=2)
    h = run_tls_case(h, 80, 16, 2, 0.03, 0x715_2026_0003_CCCC);

    return h;
}
