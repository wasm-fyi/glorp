#include "cur.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

Matrix mat_alloc(size_t rows, size_t cols) {
    Matrix m;
    m.rows = rows;
    m.cols = cols;
    m.data = (double *)glorp_calloc(rows * cols, sizeof(double));
    return m;
}

/* C = A * B using Wasm 3.0 f64x2.relaxed_madd */
void mat_mul_relaxed(const Matrix *A, const Matrix *B, Matrix *C) {
    const size_t M = A->rows;
    const size_t K = A->cols;
    const size_t N = B->cols;

    memset(C->data, 0, M * N * sizeof(double));

    for (size_t i = 0; i < M; i++) {
        double *crow = C->data + i * N;
        const double *arow = A->data + i * K;
        for (size_t k = 0; k < K; k++) {
            v128_t a_vec = wasm_f64x2_splat(arow[k]);
            const double *brow = B->data + k * N;
            size_t j = 0;
            for (; j + 1 < N; j += 2) {
                v128_t b_vec = wasm_v128_load(brow + j);
                v128_t c_vec = wasm_v128_load(crow + j);
                c_vec = wasm_f64x2_relaxed_madd(a_vec, b_vec, c_vec);
                wasm_v128_store(crow + j, c_vec);
            }
            if (j < N) {
                crow[j] += arow[k] * brow[j];
            }
        }
    }
}

/* C = A^T * B using Wasm 3.0 f64x2.relaxed_madd */
void mat_mul_at_b_relaxed(const Matrix *A, const Matrix *B, Matrix *C) {
    const size_t K = A->rows;
    const size_t M = A->cols;
    const size_t N = B->cols;

    memset(C->data, 0, M * N * sizeof(double));

    for (size_t k = 0; k < K; k++) {
        const double *arow = A->data + k * M;
        const double *brow = B->data + k * N;
        for (size_t i = 0; i < M; i++) {
            v128_t a_vec = wasm_f64x2_splat(arow[i]);
            double *crow = C->data + i * N;
            size_t j = 0;
            for (; j + 1 < N; j += 2) {
                v128_t b_vec = wasm_v128_load(brow + j);
                v128_t c_vec = wasm_v128_load(crow + j);
                c_vec = wasm_f64x2_relaxed_madd(a_vec, b_vec, c_vec);
                wasm_v128_store(crow + j, c_vec);
            }
            if (j < N) {
                crow[j] += arow[i] * brow[j];
            }
        }
    }
}

/* C = A * B^T using Wasm 3.0 f64x2.relaxed_madd */
void mat_mul_a_bt_relaxed(const Matrix *A, const Matrix *B, Matrix *C) {
    const size_t M = A->rows;
    const size_t K = A->cols;
    const size_t N = B->rows;

    for (size_t i = 0; i < M; i++) {
        const double *arow = A->data + i * K;
        double *crow = C->data + i * N;
        for (size_t j = 0; j < N; j++) {
            const double *brow = B->data + j * K;
            v128_t acc = wasm_f64x2_splat(0.0);
            size_t k = 0;
            for (; k + 1 < K; k += 2) {
                v128_t av = wasm_v128_load(arow + k);
                v128_t bv = wasm_v128_load(brow + k);
                acc = wasm_f64x2_relaxed_madd(av, bv, acc);
            }
            double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (k < K) {
                sum += arow[k] * brow[k];
            }
            crow[j] = sum;
        }
    }
}

double mat_frob_norm_relaxed(const Matrix *A) {
    const size_t len = A->rows * A->cols;
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 1 < len; i += 2) {
        v128_t v = wasm_v128_load(A->data + i);
        acc = wasm_f64x2_relaxed_madd(v, v, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < len) {
        sum += A->data[i] * A->data[i];
    }
    return sqrt(sum);
}

double mat_diff_frob_norm_relaxed(const Matrix *A, const Matrix *B) {
    const size_t len = A->rows * A->cols;
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 1 < len; i += 2) {
        v128_t va = wasm_v128_load(A->data + i);
        v128_t vb = wasm_v128_load(B->data + i);
        v128_t diff = wasm_f64x2_sub(va, vb);
        acc = wasm_f64x2_relaxed_madd(diff, diff, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < len) {
        double d = A->data[i] - B->data[i];
        sum += d * d;
    }
    return sqrt(sum);
}
