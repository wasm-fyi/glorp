#include "glorp_shim.h"
#include "linalg_simd.hpp"
#include "black_litterman.hpp"
#include "optimizer.hpp"
#include "xxhash.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

using namespace glorp::bl;

static inline uint64_t hash_double_q(uint64_t seed, double v, double scale) {
    // Saturating float-to-int conversion (exercises nontrapping-fptoint)
    double s = v * scale;
    if (s > 9.0e17) s = 9.0e17;
    if (s < -9.0e17) s = -9.0e17;
    int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return XXH64(&q, sizeof(q), seed);
}

static bool verify_kat() {
    // 3-asset textbook universe: US Equity, Intl Equity, US Aggregate Bond
    const int n = 3;
    Matrix sigma = Matrix::create(n, n);
    const double s_data[9] = {
        0.0256, 0.0168, 0.0012,
        0.0168, 0.0324, 0.0015,
        0.0012, 0.0015, 0.0036
    };
    for (int i = 0; i < 9; i++) sigma.data[i] = s_data[i];

    const double w_mkt[3] = {0.45, 0.30, 0.25};
    const double delta = 2.5;
    const double tau = 0.05;

    // 1. Zero-view test: posterior unconstrained weights MUST equal 1/(1+tau) * w_mkt
    //    (or exact w_mkt when using Sigma rather than Sigma + M^{-1}; note Sigma_BL = (1+tau)*Sigma -> w* = w_mkt/(1+tau))
    ViewSet empty_views{0, n, Matrix::create(0, n), nullptr, nullptr};
    BLResult zres = solve_black_litterman(sigma, w_mkt, delta, tau, empty_views, false);
    if (!zres.ok) return false;
    for (int i = 0; i < n; i++) {
        if (fabs(zres.er_posterior[i] - zres.pi[i]) > 1e-12) return false;
        double expected_w = w_mkt[i] / (1.0 + tau);
        if (fabs(zres.w_unconstrained[i] - expected_w) > 1e-10) return false;
    }

    // 2. Relative view: US Equity outperforms Intl Equity by +2.5% with 70% Idzorek confidence
    //    Absolute view: US Bond returns +3.2% with 50% confidence
    ViewSet views{2, n, Matrix::create(2, n),
                  static_cast<double *>(glorp_malloc(2 * sizeof(double))),
                  static_cast<double *>(glorp_malloc(2 * sizeof(double)))};
    views.P.at(0, 0) = 1.0; views.P.at(0, 1) = -1.0; views.P.at(0, 2) = 0.0;
    views.P.at(1, 0) = 0.0; views.P.at(1, 1) = 0.0;  views.P.at(1, 2) = 1.0;
    views.Q[0] = 0.025; views.conf[0] = 0.70;
    views.Q[1] = 0.032; views.conf[1] = 0.50;

    BLResult vres = solve_black_litterman(sigma, w_mkt, delta, tau, views, true);
    if (!vres.ok) return false;
    // Precision form & Woodbury canonical form MUST agree to < 1e-10
    if (vres.max_formula_diff > 1e-10) return false;
    // Bullish US vs Intl view must tilt US Equity up relative to scaled prior
    if (vres.w_unconstrained[0] <= zres.w_unconstrained[0]) return false;
    if (vres.w_unconstrained[1] >= zres.w_unconstrained[1]) return false;

    PortfolioAnalytics pa = optimize_constrained_mvo(
        vres.sigma_bl, vres.er_posterior, w_mkt, delta, 0.0, 0.75, 0.02
    );
    if (pa.euler_residual > 1e-9) return false;
    double sum_w = 0.0;
    for (int i = 0; i < n; i++) {
        if (pa.weights[i] < -1e-9 || pa.weights[i] > 0.75 + 1e-9) return false;
        sum_w += pa.weights[i];
    }
    if (fabs(sum_w - 1.0) > 1e-8) return false;
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) {
        return 0xDEAD0001ULL;
    }

    const int N = 28; // 28 global multi-asset classes
    const int F = 5;  // 5 macro factors: Equity Beta, Duration, Inflation, Credit Spread, Commodities
    const int K = 10; // 10 active investor views per regime

    uint64_t rng = 0x123456789ABCDEF0ULL;
    uint64_t digest = 14695981039346656037ULL;

    // Build deterministic 5-factor covariance structure
    Matrix B = Matrix::create(N, F);
    double *idio = static_cast<double *>(glorp_malloc(N * sizeof(double)));
    double *w_mkt = static_cast<double *>(glorp_malloc(N * sizeof(double)));

    double w_sum = 0.0;
    for (int i = 0; i < N; i++) {
        for (int f = 0; f < F; f++) {
            uint64_t r = glorp_splitmix64(&rng);
            double raw = (static_cast<double>(r & 0xFFFFU) / 65535.0) - 0.35;
            // Structured factor loadings by asset class bucket
            double bias = (i / 6 == f) ? 0.85 : 0.10;
            B.at(i, f) = raw * 0.45 + bias;
        }
        idio[i] = 0.0018 + 0.0004 * static_cast<double>(i % 7);
        w_mkt[i] = 0.015 + 0.005 * static_cast<double>((i * 5 + 3) % 11);
        w_sum += w_mkt[i];
    }
    for (int i = 0; i < N; i++) w_mkt[i] /= w_sum;

    Matrix F_cov = Matrix::create(F, F);
    const double f_vol[F] = {0.16, 0.075, 0.06, 0.085, 0.18};
    for (int i = 0; i < F; i++) {
        for (int j = 0; j < F; j++) {
            double corr = (i == j) ? 1.0 : ((i + j) % 2 == 0 ? 0.22 : -0.18);
            F_cov.at(i, j) = f_vol[i] * f_vol[j] * corr;
        }
    }

    Matrix sigma = build_factor_covariance(B, F_cov, idio);

    // Run 16 rebalancing scenarios across macro regimes and confidence calibrations
    for (int regime = 0; regime < 16; regime++) {
        double delta = 2.2 + 0.35 * static_cast<double>(regime % 4);
        double tau = 0.025 + 0.015 * static_cast<double>(regime % 3);
        bool use_idzorek = (regime & 1) == 0;

        ViewSet views{
            K, N,
            Matrix::create(K, N),
            static_cast<double *>(glorp_malloc(K * sizeof(double))),
            static_cast<double *>(glorp_malloc(K * sizeof(double)))
        };

        for (int m = 0; m < K; m++) {
            if (m < 4) {
                // Absolute return views on single assets
                int idx = (regime * 3 + m * 5) % N;
                views.P.at(m, idx) = 1.0;
                views.Q[m] = 0.035 + 0.012 * static_cast<double>((regime + m) % 5);
            } else if (m < 8) {
                // Relative pair views (long a vs short b)
                int a = (regime * 2 + m * 3) % N;
                int b = (a + 7 + m) % N;
                views.P.at(m, a) = 1.0;
                views.P.at(m, b) = -1.0;
                views.Q[m] = 0.015 + 0.008 * static_cast<double>((regime + m) % 4) * ((m & 1) ? -1.0 : 1.0);
            } else {
                // 2-vs-2 sector basket rotation views
                int a0 = (m * 2 + regime) % N;
                int a1 = (a0 + 1) % N;
                int b0 = (a0 + 12) % N;
                int b1 = (b0 + 1) % N;
                views.P.at(m, a0) = 0.5;
                views.P.at(m, a1) = 0.5;
                views.P.at(m, b0) = -0.5;
                views.P.at(m, b1) = -0.5;
                views.Q[m] = 0.022 - 0.006 * static_cast<double>(regime % 5);
            }
            views.conf[m] = 0.25 + 0.07 * static_cast<double>((regime + m) % 10);
        }

        BLResult res = solve_black_litterman(sigma, w_mkt, delta, tau, views, use_idzorek);
        if (!res.ok || res.max_formula_diff > 1e-8) {
            return 0xDEAD0002ULL + static_cast<uint64_t>(regime);
        }

        PortfolioAnalytics pa = optimize_constrained_mvo(
            res.sigma_bl, res.er_posterior, w_mkt, delta, 0.0, 0.12, 0.05
        );
        if (pa.euler_residual > 1e-8) {
            return 0xDEAD0100ULL + static_cast<uint64_t>(regime);
        }

        digest = hash_double_q(digest, pa.expected_return, 1e6);
        digest = hash_double_q(digest, pa.ex_ante_vol, 1e6);
        digest = hash_double_q(digest, pa.tracking_error, 1e6);
        digest = hash_double_q(digest, pa.sharpe_ratio, 1e5);
        digest = hash_double_q(digest, pa.info_ratio, 1e5);
        digest = XXH64(&pa.iters_used, sizeof(pa.iters_used), digest);

        for (int i = 0; i < N; i++) {
            digest = hash_double_q(digest, res.er_posterior[i], 1e6);
            digest = hash_double_q(digest, res.w_unconstrained[i], 1e6);
            digest = hash_double_q(digest, pa.weights[i], 1e6);
            digest = hash_double_q(digest, pa.risk_contrib[i], 1e6);
        }
    }

    return digest;
}
