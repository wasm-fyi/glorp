#include "gemm.hpp"

namespace glorp_blas {

template <typename T, size_t BlockM>
static void pack_a_impl(size_t m, size_t k, const T *A, size_t lda, T *pack_a) {
    size_t i = 0;
    for (; i + BlockM <= m; i += BlockM) {
        for (size_t p = 0; p < k; p++) {
            for (size_t ii = 0; ii < BlockM; ii++) {
                *pack_a++ = A[(i + ii) * lda + p];
            }
        }
    }
    if (i < m) {
        size_t rem = m - i;
        for (size_t p = 0; p < k; p++) {
            size_t ii = 0;
            for (; ii < rem; ii++) {
                *pack_a++ = A[(i + ii) * lda + p];
            }
            for (; ii < BlockM; ii++) {
                *pack_a++ = T(0);
            }
        }
    }
}

template <typename T, size_t BlockN>
static void pack_b_impl(size_t k, size_t n, const T *B, size_t ldb, T *pack_b) {
    size_t j = 0;
    for (; j + BlockN <= n; j += BlockN) {
        for (size_t p = 0; p < k; p++) {
            const T *row = B + p * ldb + j;
            for (size_t jj = 0; jj < BlockN; jj++) {
                *pack_b++ = row[jj];
            }
        }
    }
    if (j < n) {
        size_t rem = n - j;
        for (size_t p = 0; p < k; p++) {
            const T *row = B + p * ldb + j;
            size_t jj = 0;
            for (; jj < rem; jj++) {
                *pack_b++ = row[jj];
            }
            for (; jj < BlockN; jj++) {
                *pack_b++ = T(0);
            }
        }
    }
}

void pack_panel_a_f64(size_t m, size_t k, const double *A, size_t lda, double *pack_a) {
    pack_a_impl<double, MR>(m, k, A, lda, pack_a);
}

void pack_panel_b_f64(size_t k, size_t n, const double *B, size_t ldb, double *pack_b) {
    pack_b_impl<double, NR>(k, n, B, ldb, pack_b);
}

void pack_panel_a_f32(size_t m, size_t k, const float *A, size_t lda, float *pack_a) {
    pack_a_impl<float, MR>(m, k, A, lda, pack_a);
}

void pack_panel_b_f32(size_t k, size_t n, const float *B, size_t ldb, float *pack_b) {
    pack_b_impl<float, NR>(k, n, B, ldb, pack_b);
}

} // namespace glorp_blas
