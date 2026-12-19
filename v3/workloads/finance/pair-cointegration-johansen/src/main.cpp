#include "coint.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static double next_normal(uint64_t *rng) {
    uint64_t r1 = glorp_splitmix64(rng);
    uint64_t r2 = glorp_splitmix64(rng);
    double u1 = (double)((r1 >> 11) + 1) * (1.0 / 9007199254740994.0);
    double u2 = (double)((r2 >> 11) + 1) * (1.0 / 9007199254740994.0);
    return sqrt(-2.0 * log(u1)) * cos(6.283185307179586 * u2);
}

/* Generates a K-asset basket with `true_factors` stochastic trends (rank = K - true_factors). */
static void synthesize_basket(
    Matrix &prices,
    int n_obs,
    int k_assets,
    int true_factors,
    uint64_t seed
) {
    uint64_t rng = seed;
    double factors[MAX_ASSETS] = {0};
    double ou_state[MAX_ASSETS] = {0};

    for (int t = 0; t < n_obs; t++) {
        for (int f = 0; f < true_factors; f++) {
            factors[f] += 0.35 * next_normal(&rng);
        }
        for (int c = 0; c < k_assets; c++) {
            /* Mean-reverting idiosyncratic error (OU) around factor loading */
            double speed = 0.16 + 0.04 * (double)(c % 3);
            ou_state[c] = ou_state[c] * (1.0 - speed) + 0.18 * next_normal(&rng);

            double trend = 0.0;
            for (int f = 0; f < true_factors; f++) {
                double loading = 1.0 + 0.25 * (double)((c + f) % 3);
                trend += loading * factors[f];
            }
            if (true_factors >= k_assets) {
                /* Pure non-cointegrated independent random walk */
                trend += ou_state[c] * 3.0 + (double)t * 0.01 * (double)(c + 1);
            }
            prices.at(t, c) = 100.0 + trend + ou_state[c];
        }
    }
}

static inline int64_t quantize_sat(double v, double scale) {
    double s = v * scale;
    if (s >= 9.0e15) return 9000000000000000LL;
    if (s <= -9.0e15) return -9000000000000000LL;
    return (int64_t)s;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    struct BasketSpec {
        int n_obs;
        int k_assets;
        int factors;
        int lags;
    };

    static const BasketSpec SPECS[6] = {
        { 480, 5, 2, 2 }, /* 5-asset rates curve (rank 3) */
        { 480, 4, 1, 2 }, /* 4-asset energy crack spread (rank 3) */
        { 480, 6, 2, 3 }, /* 6-asset equity stat-arb basket (rank 4) */
        { 480, 4, 2, 2 }, /* 4-asset FX carry majors (rank 2) */
        { 480, 5, 3, 2 }, /* 5-asset metals basket (rank 2) */
        { 480, 4, 4, 2 }, /* 4-asset un-cointegrated random walk control (rank 0) */
    };

    uint64_t digest = glorp_fnv1a64_init();
    double col0[MAX_OBS];
    double col1[MAX_OBS];

    for (int b = 0; b < 6; b++) {
        const BasketSpec &sp = SPECS[b];
        Matrix prices = mat_alloc(sp.n_obs, sp.k_assets);
        synthesize_basket(prices, sp.n_obs, sp.k_assets, sp.factors, 0x434f494e54000001ULL + (uint64_t)b * 0x9e3779b97f4a7c15ULL);

        for (int t = 0; t < sp.n_obs; t++) {
            col0[t] = prices.at(t, 0);
            col1[t] = prices.at(t, 1);
        }

        /* 1. Single-series ADF unit-root test + Engle-Granger pair test */
        AdfResult adf0 = run_adf_test(col0, sp.n_obs, 4, true);
        AdfResult eg01 = run_engle_granger_pair(col0, col1, sp.n_obs, 4);

        /* 2. Full Johansen VECM generalized eigenvalue trace/max test */
        JohansenResult joh = run_johansen_test(prices, sp.lags);

        int64_t pack[32];
        int p = 0;
        pack[p++] = (int64_t)adf0.best_lag;
        pack[p++] = quantize_sat(adf0.t_stat, 10000.0);
        pack[p++] = (int64_t)eg01.stationary_5pct;
        pack[p++] = quantize_sat(eg01.t_stat, 10000.0);
        pack[p++] = quantize_sat(eg01.half_life, 1000.0);
        pack[p++] = (int64_t)joh.estimated_rank;
        for (int i = 0; i < joh.k_assets; i++) {
            pack[p++] = quantize_sat(joh.eigenvalues[i], 1000000.0);
            pack[p++] = quantize_sat(joh.trace_stats[i], 10000.0);
            pack[p++] = quantize_sat(joh.beta_top[i], 10000.0);
            pack[p++] = quantize_sat(joh.alpha_top[i], 10000.0);
        }

        digest = XXH64(pack, (size_t)p * sizeof(int64_t), digest ^ (uint64_t)b);
    }

    return digest;
}
