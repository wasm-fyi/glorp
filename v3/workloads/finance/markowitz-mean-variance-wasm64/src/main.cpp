#include "frontier.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

using namespace markowitz;

namespace {

inline double box_muller_normal(uint64_t *rng) {
    uint64_t u1_bits = glorp_splitmix64(rng);
    uint64_t u2_bits = glorp_splitmix64(rng);
    double u1 = ((u1_bits >> 11) + 0.5) * (1.0 / 9007199254740992.0);
    double u2 = ((u2_bits >> 11) + 0.5) * (1.0 / 9007199254740992.0);
    if (u1 < 1e-12) u1 = 1e-12;
    return sqrt(-2.0 * log(u1)) * cos(6.28318530717958647692 * u2);
}

void synthesize_factor_panel(
    size_t T,
    size_t N,
    uint64_t seed,
    double vol_scale,
    double corr_tilt,
    ReturnPanel &panel
) {
    panel.T = T;
    panel.N = N;
    panel.returns = static_cast<double *>(glorp_calloc(T * N, sizeof(double)));
    panel.mean_ann = static_cast<double *>(glorp_calloc(N, sizeof(double)));

    double alpha_ann[MAX_ASSETS];
    double betas[MAX_ASSETS][4];
    double idio_vol[MAX_ASSETS];

    uint64_t rng = seed;
    for (size_t i = 0; i < N; ++i) {
        size_t cls = i % 4; // 0: Equities, 1: Credit/IG, 2: Sov Rates, 3: Commodities/FX
        double u_a = ((glorp_splitmix64(&rng) >> 11) * (1.0 / 9007199254740992.0));
        if (cls == 0) {
            alpha_ann[i] = 0.055 + 0.085 * u_a;
            betas[i][0] = 0.75 + 0.55 * u_a;
            betas[i][1] = -0.15 + 0.45 * ((i % 3) * 0.5);
            betas[i][2] = -0.10;
            betas[i][3] = 0.10 * ((i & 1) ? 1.0 : -1.0);
            idio_vol[i] = (0.11 + 0.07 * u_a) * vol_scale;
        } else if (cls == 1) {
            alpha_ann[i] = 0.038 + 0.035 * u_a;
            betas[i][0] = 0.28 + 0.20 * u_a;
            betas[i][1] = 0.45;
            betas[i][2] = 0.35;
            betas[i][3] = -0.05;
            idio_vol[i] = (0.045 + 0.025 * u_a) * vol_scale;
        } else if (cls == 2) {
            alpha_ann[i] = 0.028 + 0.022 * u_a;
            betas[i][0] = -0.22 * (1.0 - corr_tilt);
            betas[i][1] = 0.15;
            betas[i][2] = 0.85;
            betas[i][3] = -0.15;
            idio_vol[i] = (0.04 + 0.03 * u_a) * vol_scale;
        } else {
            alpha_ann[i] = 0.042 + 0.065 * u_a;
            betas[i][0] = 0.25 + 0.30 * u_a;
            betas[i][1] = -0.10;
            betas[i][2] = -0.25;
            betas[i][3] = 0.78 + 0.35 * u_a;
            idio_vol[i] = (0.13 + 0.08 * u_a) * vol_scale;
        }
    }

    const double sqrt_252 = sqrt(252.0);
    const double factor_vols[4] = {0.16 * vol_scale, 0.07 * vol_scale, 0.065 * vol_scale, 0.18 * vol_scale};

    for (size_t t = 0; t < T; ++t) {
        double f[4];
        for (size_t k = 0; k < 4; ++k) {
            f[k] = (box_muller_normal(&rng) * factor_vols[k]) / sqrt_252;
        }
        double *row = panel.returns + t * N;
        for (size_t i = 0; i < N; ++i) {
            double eps = (box_muller_normal(&rng) * idio_vol[i]) / sqrt_252;
            double sys = betas[i][0] * f[0] + betas[i][1] * f[1] + betas[i][2] * f[2] + betas[i][3] * f[3];
            row[i] = (alpha_ann[i] / 252.0) + sys + eps;
        }
    }
}

inline int64_t q64(double v) {
    double scaled = v * 1e9;
    if (scaled > 9e17) scaled = 9e17;
    if (scaled < -9e17) scaled = -9e17;
    return static_cast<int64_t>(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
}

void hash_frontier(uint64_t *seed, const FrontierResult &res, size_t n_assets) {
    int64_t hdr[4] = {
        q64(res.lw_shrinkage),
        q64(res.gmv_vol),
        q64(res.gmv_ret),
        q64(res.max_sharpe)
    };
    *seed = XXH64(hdr, sizeof(hdr), *seed);
    uint64_t tidx = static_cast<uint64_t>(res.tangency_idx);
    *seed = XXH64(&tidx, sizeof(tidx), *seed);

    for (size_t k = 0; k < res.count; ++k) {
        const FrontierPoint &pt = res.points[k];
        int64_t metrics[5] = {
            q64(pt.realized_return),
            q64(pt.volatility),
            q64(pt.sharpe),
            q64(pt.effective_n),
            q64(pt.div_ratio)
        };
        *seed = XXH64(metrics, sizeof(metrics), *seed);
        int64_t wq[MAX_ASSETS];
        for (size_t i = 0; i < n_assets; ++i) {
            wq[i] = q64(pt.weights[i]);
        }
        *seed = XXH64(wq, n_assets * sizeof(int64_t), *seed);
    }
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    struct RegimeSpec {
        size_t T;
        size_t N;
        uint64_t seed;
        double vol_scale;
        double corr_tilt;
        double max_weight;
        double rf;
        size_t pts;
    };

    const RegimeSpec regimes[3] = {
        { 252, 24, 0xA1B2C3D4E5F60001ULL, 1.00, 0.00, 0.20, 0.0425, 21 },
        { 252, 32, 0xB2C3D4E5F6010002ULL, 1.55, 0.45, 0.16, 0.0475, 21 },
        { 300, 36, 0xC3D4E5F601020003ULL, 1.25, 0.20, 0.14, 0.0350, 21 },
    };

    uint64_t digest = 0x9E3779B97F4A7C15ULL;

    for (size_t r = 0; r < 3; ++r) {
        ReturnPanel panel;
        synthesize_factor_panel(
            regimes[r].T,
            regimes[r].N,
            regimes[r].seed,
            regimes[r].vol_scale,
            regimes[r].corr_tilt,
            panel
        );

        FrontierResult *res = static_cast<FrontierResult *>(glorp_calloc(1, sizeof(FrontierResult)));
        bool ok = trace_efficient_frontier(
            panel,
            regimes[r].max_weight,
            regimes[r].rf,
            regimes[r].pts,
            *res
        );
        if (!ok) {
            return 0xDEAD000100000000ULL | r;
        }

        // Verify monotonicity of efficient frontier variance and KKT optimality
        for (size_t k = 0; k < res->count; ++k) {
            if (!res->points[k].converged || res->points[k].kkt_residual > 1e-6) {
                return 0xDEAD000200000000ULL | (r << 8) | k;
            }
            if (k > 0 && res->points[k].volatility + 1e-7 < res->points[k - 1].volatility) {
                return 0xDEAD000300000000ULL | (r << 8) | k;
            }
        }

        hash_frontier(&digest, *res, regimes[r].N);
    }

    return digest;
}
