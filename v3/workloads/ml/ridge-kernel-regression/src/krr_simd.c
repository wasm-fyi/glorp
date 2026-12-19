#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <wasm_simd128.h>
#include "xxhash.h"

uint64_t krr_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

static inline float sq_dist_f32_relaxed(const float *a, const float *b, int32_t dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t diff = wasm_f32x4_sub(va, vb);
        acc = wasm_f32x4_relaxed_madd(diff, diff, acc);
    }
    float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
              (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < dim; i++) {
        float d = a[i] - b[i];
        s += d * d;
    }
    return s;
}

static inline float l1_dist_f32_simd(const float *a, const float *b, int32_t dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t diff = wasm_f32x4_abs(wasm_f32x4_sub(va, vb));
        acc = wasm_f32x4_add(acc, diff);
    }
    float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
              (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < dim; i++) {
        s += fabsf(a[i] - b[i]);
    }
    return s;
}

static void gram_rows_tail(
    const float *x_rows,
    const float *x_cols,
    float *gram,
    int32_t r,
    int32_t n_rows,
    int32_t n_cols,
    int32_t dim,
    float gamma,
    int32_t kind // 0 = RBF, 1 = Laplacian
) {
    if (r >= n_rows) return;
    const float *row_a = &x_rows[(size_t)r * (size_t)dim];
    float *out_row = &gram[(size_t)r * (size_t)n_cols];

    for (int32_t c = 0; c < n_cols; c++) {
        const float *row_b = &x_cols[(size_t)c * (size_t)dim];
        float dist = (kind == 0)
            ? sq_dist_f32_relaxed(row_a, row_b, dim)
            : l1_dist_f32_simd(row_a, row_b, dim);
        out_row[c] = expf(-gamma * dist);
    }

    __attribute__((musttail))
    return gram_rows_tail(x_rows, x_cols, gram, r + 1, n_rows, n_cols, dim, gamma, kind);
}

void krr_build_gram(
    const float *x_rows,
    const float *x_cols,
    float *gram,
    int32_t n_rows,
    int32_t n_cols,
    int32_t dim,
    float gamma,
    int32_t kind
) {
    gram_rows_tail(x_rows, x_cols, gram, 0, n_rows, n_cols, dim, gamma, kind);
}

float krr_dot_f32(const float *a, const float *b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
              (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < n; i++) {
        s += a[i] * b[i];
    }
    return s;
}
