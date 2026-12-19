#include "gemm.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline int64_t quantize(double v, double scale) {
    double s = v * scale;
    return static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

template <typename T>
static void fill_matrix(T *mat, size_t rows, size_t cols, uint64_t seed) {
    uint64_t rng = seed;
    for (size_t i = 0; i < rows; i++) {
        for (size_t j = 0; j < cols; j++) {
            double u = static_cast<double>(glorp_splitmix64(&rng) >> 11) * (1.0 / static_cast<double>(1ULL << 53));
            mat[i * cols + j] = static_cast<T>((u - 0.5) * 2.0 + 0.1 * sin(0.17 * static_cast<double>(i + j)));
        }
    }
}

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = 0x517cc1b727220a95ULL;

    // 1. Two non-multiple-of-tile DGEMM workloads
    const size_t d_shapes[2][3] = {
        { 96, 84, 100 },
        { 131, 115, 77 }
    };

    for (size_t s = 0; s < 2; s++) {
        size_t M = d_shapes[s][0];
        size_t N = d_shapes[s][1];
        size_t K = d_shapes[s][2];

        auto *A = static_cast<double *>(glorp_malloc(M * K * sizeof(double)));
        auto *B = static_cast<double *>(glorp_malloc(K * N * sizeof(double)));
        auto *C = static_cast<double *>(glorp_malloc(M * N * sizeof(double)));

        fill_matrix(A, M, K, 0x1111222233334444ULL + s * 31ULL);
        fill_matrix(B, K, N, 0x5555666677778888ULL + s * 37ULL);
        fill_matrix(C, M, N, 0x9999aaaabbbbccccULL + s * 41ULL);

        // Spot-check diagonal against direct reference inner products (using known beta=0.5 * C_init)
        auto *C_diag = static_cast<double *>(glorp_malloc((M < N ? M : N) * sizeof(double)));
        for (size_t d = 0; d < M && d < N; d++) {
            C_diag[d] = C[d * N + d];
        }

        glorp_blas::gotoblas_dgemm(M, N, K, 1.25, A, K, B, N, 0.5, C, N);

        double ref_err = 0.0;
        for (size_t d = 0; d < M && d < N; d += 11) {
            double ref = 0.0;
            for (size_t k = 0; k < K; k++) {
                ref += A[d * K + k] * B[k * N + d];
            }
            double expected = 1.25 * ref + 0.5 * C_diag[d];
            ref_err += fabs(C[d * N + d] - expected);
        }
        glorp_free(C_diag);

        auto *qbuf = static_cast<int64_t *>(glorp_malloc((M * N + 1) * sizeof(int64_t)));
        for (size_t i = 0; i < M * N; i++) {
            qbuf[i] = quantize(C[i], 1e5);
        }
        qbuf[M * N] = quantize(ref_err, 1e4);

        uint64_t h = XXH64(qbuf, (M * N + 1) * sizeof(int64_t), acc);
        acc = ((acc << 19) | (acc >> 45)) ^ h;

        glorp_free(qbuf);
        glorp_free(C);
        glorp_free(B);
        glorp_free(A);
    }

    // 2. SGEMM workload (195 x 163 x 129)
    {
        const size_t M = 195, N = 163, K = 129;
        auto *A = static_cast<float *>(glorp_malloc(M * K * sizeof(float)));
        auto *B = static_cast<float *>(glorp_malloc(K * N * sizeof(float)));
        auto *C = static_cast<float *>(glorp_malloc(M * N * sizeof(float)));

        fill_matrix(A, M, K, 0xabcdef0123456789ULL);
        fill_matrix(B, K, N, 0xfedcba9876543210ULL);

        glorp_blas::gotoblas_sgemm(M, N, K, 1.0f, A, K, B, N, 0.0f, C, N);

        auto *qbuf = static_cast<int64_t *>(glorp_malloc(M * N * sizeof(int64_t)));
        for (size_t i = 0; i < M * N; i++) {
            qbuf[i] = quantize(static_cast<double>(C[i]), 1e3);
        }
        uint64_t h = XXH64(qbuf, M * N * sizeof(int64_t), acc);
        acc = ((acc << 13) | (acc >> 51)) ^ h;

        glorp_free(qbuf);
        glorp_free(C);
        glorp_free(B);
        glorp_free(A);
    }

    return acc;
}
