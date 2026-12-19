#include "gmm.hpp"
#include "xxhash.h"
#include <math.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

static double uniform01(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng);
    return (static_cast<double>(u >> 11) + 0.5) / 9007199254740992.0;
}

static double normal01(uint64_t *rng) {
    double u1 = uniform01(rng);
    double u2 = uniform01(rng);
    if (u1 < 1e-12) u1 = 1e-12;
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

static Dataset generate_anisotropic_gmm_data(int32_t N, int32_t D, int32_t K, uint64_t seed) {
    uint64_t rng = seed;
    Dataset ds;
    ds.N = N;
    ds.D = D;
    ds.X = ArenaBuf<double>::alloc(N * D);

    ArenaBuf<double> centers = ArenaBuf<double>::alloc(K * D);
    ArenaBuf<double> factors = ArenaBuf<double>::alloc(K * D * D);
    ArenaBuf<double> z = ArenaBuf<double>::alloc(D);

    for (int32_t k = 0; k < K; k++) {
        for (int32_t d = 0; d < D; d++) {
            centers[k * D + d] = (uniform01(&rng) - 0.5) * 8.0;
        }
        // Lower-triangular Cholesky factor for anisotropic correlated cluster covariance
        for (int32_t i = 0; i < D; i++) {
            for (int32_t j = 0; j <= i; j++) {
                if (i == j) {
                    factors[k * D * D + i * D + j] = 0.45 + 0.65 * uniform01(&rng);
                } else {
                    factors[k * D * D + i * D + j] = (uniform01(&rng) - 0.5) * 0.7;
                }
            }
        }
    }

    for (int32_t n = 0; n < N; n++) {
        int32_t comp = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(K));
        for (int32_t d = 0; d < D; d++) z[d] = normal01(&rng);
        double *row = ds.row_mut(n);
        const double *mu = &centers[comp * D];
        const double *L = &factors[comp * D * D];
        for (int32_t i = 0; i < D; i++) {
            double val = mu[i];
            for (int32_t j = 0; j <= i; j++) {
                val += L[i * D + j] * z[j];
            }
            row[i] = val;
        }
    }
    return ds;
}

static uint64_t fold_em_stats(uint64_t h, const EmStats &st) {
    uint64_t buf[6];
    buf[0] = static_cast<uint64_t>(st.iters);
    buf[1] = static_cast<uint64_t>(static_cast<int64_t>(st.init_log_likelihood * 10000.0));
    buf[2] = static_cast<uint64_t>(static_cast<int64_t>(st.log_likelihood * 10000.0));
    buf[3] = static_cast<uint64_t>(static_cast<int64_t>(st.bic * 10000.0));
    buf[4] = st.resp_hash;
    buf[5] = st.param_hash;
    return XXH64(buf, sizeof(buf), h);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = 0xCBF29CE484222325ULL;

    // Problem 1: N=200, D=6, K=4 full-covariance GMM
    Dataset ds1 = generate_anisotropic_gmm_data(200, 6, 4, 0x6AA10001ULL);
    GmmModel m1 = gmm_init_kmeanspp(ds1, 4, 1e-4, 0x6AA20001ULL);
    EmStats s1 = gmm_fit_em(m1, ds1, 45, 1e-5);
    h = fold_em_stats(h, s1);

    // Problem 2: N=160, D=8, K=5 higher-dimensional full-covariance GMM
    Dataset ds2 = generate_anisotropic_gmm_data(160, 8, 5, 0x6AA10002ULL);
    GmmModel m2 = gmm_init_kmeanspp(ds2, 5, 1e-4, 0x6AA20002ULL);
    EmStats s2 = gmm_fit_em(m2, ds2, 40, 1e-5);
    h = fold_em_stats(h, s2);

    return h;
}
