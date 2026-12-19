#include "cur.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static Matrix make_low_rank_matrix(size_t m, size_t n, size_t true_rank, uint64_t seed) {
    uint64_t rng = seed;
    Matrix L = mat_alloc(m, true_rank);
    Matrix R = mat_alloc(true_rank, n);

    for (size_t i = 0; i < m; i++) {
        for (size_t r = 0; r < true_rank; r++) {
            double phase = 0.31 * (double)(i + 1) * (double)(r + 1);
            double u = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / (double)(1ULL << 53));
            /* Introduce non-uniform row leverage spikes */
            double spike = (i % 7 == 0) ? 2.4 : 1.0;
            L.data[i * true_rank + r] = spike * (sin(phase) + 0.4 * (u - 0.5)) / (1.0 + 0.35 * (double)r);
        }
    }
    for (size_t r = 0; r < true_rank; r++) {
        for (size_t j = 0; j < n; j++) {
            double phase = 0.23 * (double)(j + 1) * (double)(r + 1);
            double u = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / (double)(1ULL << 53));
            double spike = (j % 5 == 0) ? 2.2 : 1.0;
            R.data[r * n + j] = spike * (cos(phase) + 0.4 * (u - 0.5));
        }
    }

    Matrix A = mat_alloc(m, n);
    mat_mul_relaxed(&L, &R, &A);

    /* Add small deterministic measurement noise */
    for (size_t i = 0; i < m * n; i++) {
        double u = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / (double)(1ULL << 53));
        A.data[i] += 0.015 * (u - 0.5);
    }

    glorp_free(L.data);
    glorp_free(R.data);
    return A;
}

static inline int64_t quantize_f64(double v, double scale) {
    double s = v * scale;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t configs[3][5] = {
        { 48, 36, 6, 12, 12 },
        { 64, 48, 8, 16, 16 },
        { 72, 54, 10, 18, 18 }
    };

    uint64_t acc = 0x9e3779b97f4a7c15ULL;

    for (size_t idx = 0; idx < 3; idx++) {
        size_t m = configs[idx][0];
        size_t n = configs[idx][1];
        size_t k = configs[idx][2];
        size_t c = configs[idx][3];
        size_t r = configs[idx][4];

        Matrix A = make_low_rank_matrix(m, n, k, 0xfeedfacecafe0001ULL + idx * 97ULL);
        CurResult res = cur_decompose(&A, k, c, r, 0x123456789abcdef0ULL ^ (idx * 0x10001ULL));

        int64_t *qbuf = (int64_t *)glorp_malloc((c * r + c + r + 2) * sizeof(int64_t));
        size_t pos = 0;
        for (size_t i = 0; i < c; i++) {
            qbuf[pos++] = (int64_t)res.col_idx[i];
        }
        for (size_t i = 0; i < r; i++) {
            qbuf[pos++] = (int64_t)res.row_idx[i];
        }
        for (size_t i = 0; i < c * r; i++) {
            qbuf[pos++] = quantize_f64(res.U.data[i], 1e5);
        }
        qbuf[pos++] = quantize_f64(res.rel_err_cur, 1e6);
        qbuf[pos++] = quantize_f64(res.rel_err_skel, 1e5);

        uint64_t h = XXH64(qbuf, pos * sizeof(int64_t), acc);
        acc = ((acc << 17) | (acc >> 47)) ^ h;

        glorp_free(qbuf);
        glorp_free(res.col_idx);
        glorp_free(res.row_idx);
        glorp_free(res.C.data);
        glorp_free(res.U.data);
        glorp_free(res.R.data);
        glorp_free(A.data);
    }

    return acc;
}
