#include "jacobi_svd.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline double rng_f64(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng);
    return static_cast<double>(z >> 11) * (1.0 / static_cast<double>(1ULL << 53));
}

static inline int64_t round_i64(double x) {
    return x >= 0.0 ? static_cast<int64_t>(x + 0.5) : static_cast<int64_t>(x - 0.5);
}

/* Applies a random Givens rotation sequence to columns/rows to scramble a graded spectrum. */
static void apply_random_orthogonal_left(ColMatrix &a, uint64_t *rng) {
    const size_t m = a.rows;
    const size_t n = a.cols;
    for (int pass = 0; pass < 3; pass++) {
        for (size_t i = 0; i + 1 < m; i++) {
            double theta = (rng_f64(rng) - 0.5) * 3.141592653589793;
            double c = cos(theta);
            double s = sin(theta);
            for (size_t j = 0; j < n; j++) {
                double x0 = a(i, j);
                double x1 = a(i + 1, j);
                a(i, j)     = c * x0 - s * x1;
                a(i + 1, j) = s * x0 + c * x1;
            }
        }
    }
}

static void apply_random_orthogonal_right(ColMatrix &a, uint64_t *rng) {
    const size_t m = a.rows;
    const size_t n = a.cols;
    for (int pass = 0; pass < 3; pass++) {
        for (size_t j = 0; j + 1 < n; j++) {
            double theta = (rng_f64(rng) - 0.5) * 3.141592653589793;
            double c = cos(theta);
            double s = sin(theta);
            for (size_t i = 0; i < m; i++) {
                double x0 = a(i, j);
                double x1 = a(i, j + 1);
                a(i, j)     = c * x0 - s * x1;
                a(i, j + 1) = s * x0 + c * x1;
            }
        }
    }
}

static ColMatrix make_graded_spectrum_matrix(size_t m, size_t n, uint64_t seed) {
    ColMatrix a = ColMatrix::create(m, n);
    uint64_t rng = seed;
    for (size_t k = 0; k < n; k++) {
        /* Exponentially graded singular values from 1.0 down to 1e-8 */
        double frac = static_cast<double>(k) / static_cast<double>(n - 1);
        a(k, k) = pow(10.0, -8.0 * frac);
    }
    apply_random_orthogonal_left(a, &rng);
    apply_random_orthogonal_right(a, &rng);
    return a;
}

static ColMatrix make_scaled_hilbert_toeplitz(size_t m, size_t n) {
    ColMatrix a = ColMatrix::create(m, n);
    for (size_t j = 0; j < n; j++) {
        double col_scale = pow(2.0, -0.15 * static_cast<double>(j));
        for (size_t i = 0; i < m; i++) {
            double h = 1.0 / static_cast<double>(i + j + 1);
            double osc = 0.25 * sin(0.21 * static_cast<double>(i) - 0.37 * static_cast<double>(j));
            a(i, j) = col_scale * (h + osc);
        }
    }
    return a;
}

static ColMatrix make_dense_nonsymmetric(size_t m, size_t n, uint64_t seed) {
    ColMatrix a = ColMatrix::create(m, n);
    uint64_t rng = seed;
    for (size_t j = 0; j < n; j++) {
        for (size_t i = 0; i < m; i++) {
            a(i, j) = (rng_f64(&rng) - 0.48) * (1.0 + 0.5 * cos(0.1 * static_cast<double>(i + j)));
        }
    }
    return a;
}

static uint64_t run_case_and_hash(uint64_t seed, const ColMatrix &a) {
    JacobiSvdResult res = compute_one_sided_jacobi_svd(a, 24, 1e-13);
    double rel_recon = 0.0, u_ortho = 0.0, v_ortho = 0.0;
    verify_svd_accuracy(a, res, rel_recon, u_ortho, v_ortho);

    XXH64_state_t st;
    XXH64_reset(&st, seed);
    XXH64_update(&st, &res.sweeps, sizeof(res.sweeps));
    XXH64_update(&st, &res.rotations, sizeof(res.rotations));

    for (size_t j = 0; j < a.cols; j++) {
        int64_t qs = round_i64(res.sigma[j] * 1e11);
        XXH64_update(&st, &qs, sizeof(qs));
    }
    /* Hash first 4 rows of U and all rows of V (invariant up to sign per singular vector) */
    for (size_t j = 0; j < a.cols; j++) {
        double abs_u_sum = 0.0;
        for (size_t i = 0; i < a.rows; i++) {
            abs_u_sum += fabs(res.u(i, j));
        }
        int64_t qu = round_i64(abs_u_sum * 1e9);
        XXH64_update(&st, &qu, sizeof(qu));
    }

    int64_t qr = round_i64(rel_recon * 1e12);
    int64_t quo = round_i64(u_ortho * 1e12);
    int64_t qvo = round_i64(v_ortho * 1e12);
    XXH64_update(&st, &qr, sizeof(qr));
    XXH64_update(&st, &quo, sizeof(quo));
    XXH64_update(&st, &qvo, sizeof(qvo));
    return XXH64_digest(&st);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 14695981039346656037ULL;

    ColMatrix a1 = make_graded_spectrum_matrix(64, 48, 0xFACEB00C12345678ULL);
    h = run_case_and_hash(h, a1);

    ColMatrix a2 = make_scaled_hilbert_toeplitz(68, 40);
    h = run_case_and_hash(h, a2);

    ColMatrix a3 = make_dense_nonsymmetric(52, 52, 0x9876543210ABCDEFULL);
    h = run_case_and_hash(h, a3);

    return h;
}
