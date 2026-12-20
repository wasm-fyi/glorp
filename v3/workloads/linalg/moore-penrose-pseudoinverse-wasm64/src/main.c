#include "glorp_shim.h"
#include "pseudoinv.h"
#include "svd_jacobi.h"
#include <math.h>
#include <stdint.h>

static uint64_t quantize_hash(uint64_t h, double v, double scale) {
    double clean = (v == 0.0) ? 0.0 : v;
    double scaled = clean * scale;
    if (scaled > 9.0e15) scaled = 9.0e15;
    if (scaled < -9.0e15) scaled = -9.0e15;
    int64_t q = (int64_t)(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

static double rand_signed(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return 2.0 * ((double)u * (1.0 / 9007199254740992.0)) - 1.0;
}

static void build_rank_deficient_jacobian(double *J, size_t m, size_t n, size_t true_rank, uint64_t *rng) {
    for (size_t i = 0; i < m * n; i++) J[i] = 0.0;
    double *u = (double *)glorp_malloc(m * sizeof(double));
    double *v = (double *)glorp_malloc(n * sizeof(double));
    for (size_t k = 0; k < true_rank; k++) {
        for (size_t i = 0; i < m; i++) u[i] = rand_signed(rng);
        for (size_t j = 0; j < n; j++) v[j] = rand_signed(rng);
        double w = 2.0 / (1.0 + 0.25 * (double)k);
        for (size_t i = 0; i < m; i++) {
            for (size_t j = 0; j < n; j++) {
                J[i * n + j] += w * u[i] * v[j];
            }
        }
    }
    /* Add near-nullspace singular modes at ~1e-8 to exercise Tikhonov vs truncation */
    for (size_t k = true_rank; k < (m < n ? m : n); k++) {
        for (size_t i = 0; i < m; i++) u[i] = rand_signed(rng);
        for (size_t j = 0; j < n; j++) v[j] = rand_signed(rng);
        double w = (k == true_rank) ? 1.0e-5 : 0.0;
        if (w > 0.0) {
            for (size_t i = 0; i < m; i++) {
                for (size_t j = 0; j < n; j++) {
                    J[i * n + j] += w * u[i] * v[j];
                }
            }
        }
    }
}

static uint64_t run_case(size_t m, size_t n, size_t true_rank, double lambda, uint64_t *rng, uint64_t acc) {
    double *J = (double *)glorp_malloc(m * n * sizeof(double));
    double *b = (double *)glorp_malloc(m * sizeof(double));
    double *x_tikh = (double *)glorp_malloc(n * sizeof(double));
    double *pinv_tikh = (double *)glorp_malloc(n * m * sizeof(double));
    if (!J || !b || !x_tikh || !pinv_tikh) return 0xDEAD300000000001ULL;

    build_rank_deficient_jacobian(J, m, n, true_rank, rng);
    for (size_t i = 0; i < m; i++) b[i] = rand_signed(rng);

    ThinSvd svd;
    if (compute_thin_svd(J, m, n, &svd) != 0) return 0xDEAD300000000002ULL;

    PinvMetrics metrics;
    if (compute_pinv_and_solve(J, m, n, b, 1.0e-8, lambda, x_tikh, pinv_tikh, &metrics, &svd) != 0) {
        return 0xDEAD300000000003ULL;
    }

    if (metrics.mp_id1 > 1.0e-8 || metrics.mp_id2 > 1.0e-8 ||
        metrics.mp_id3 > 1.0e-8 || metrics.mp_id4 > 1.0e-8 ||
        metrics.tikhonov_normal_res > 1.0e-9) {
        return 0xDEAD300000000004ULL;
    }

    uint64_t h = acc;
    h = glorp_fnv1a64_u64(h, (uint64_t)svd.sweeps);
    h = glorp_fnv1a64_u64(h, (uint64_t)metrics.eff_rank);
    h = quantize_hash(h, metrics.mp_id1, 1.0e13);
    h = quantize_hash(h, metrics.mp_id2, 1.0e13);
    h = quantize_hash(h, metrics.tikhonov_normal_res, 1.0e13);
    h = quantize_hash(h, metrics.data_misfit, 1.0e8);
    h = quantize_hash(h, metrics.sol_norm, 1.0e8);

    for (size_t k = 0; k < svd.r; k += 2) {
        h = quantize_hash(h, svd.S[k], 1.0e6);
    }
    for (size_t i = 0; i < n; i += 3) {
        h = quantize_hash(h, x_tikh[i], 1.0e6);
    }
    for (size_t i = 0; i < n * m; i += 19) {
        h = quantize_hash(h, pinv_tikh[i], 1.0e6);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x50494E5654494B48ULL;
    uint64_t acc = glorp_fnv1a64_init();

    /* Overdetermined rank-deficient 40x24 Jacobian */
    acc = run_case(40, 24, 18, 0.05, &rng, acc);
    if ((acc >> 32) == 0xDEAD3000ULL) return acc;

    /* Square rank-deficient 32x32 Jacobian */
    acc = run_case(32, 32, 24, 0.01, &rng, acc);
    if ((acc >> 32) == 0xDEAD3000ULL) return acc;

    /* Underdetermined rank-deficient 20x36 Jacobian */
    acc = run_case(20, 36, 15, 0.10, &rng, acc);
    if ((acc >> 32) == 0xDEAD3000ULL) return acc;

    return acc;
}
