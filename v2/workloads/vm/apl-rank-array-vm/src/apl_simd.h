#ifndef APL_SIMD_H
#define APL_SIMD_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

enum {
    APL_OP_ADD = 0,
    APL_OP_SUB = 1,
    APL_OP_MUL = 2,
    APL_OP_MIN = 3,
    APL_OP_MAX = 4
};

static inline void apl_bulk_copy(void *dst, const void *src, int32_t bytes) {
    if (bytes > 0) {
        __builtin_memcpy(dst, src, (size_t)bytes);
    }
}

static inline void apl_iota_i32_simd(int32_t *dst, int32_t n, int32_t start) {
    v128_t cur = wasm_i32x4_make(start, start + 1, start + 2, start + 3);
    v128_t step = wasm_i32x4_splat(4);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(&dst[i], cur);
        cur = wasm_i32x4_add(cur, step);
    }
    for (; i < n; i++) {
        dst[i] = start + i;
    }
}

static inline void apl_iota_f64_simd(double *dst, int32_t n, double start) {
    v128_t cur = wasm_f64x2_make(start, start + 1.0);
    v128_t step = wasm_f64x2_splat(2.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        wasm_v128_store(&dst[i], cur);
        cur = wasm_f64x2_add(cur, step);
    }
    for (; i < n; i++) {
        dst[i] = start + (double)i;
    }
}

static inline void apl_binop_i32_simd(int32_t op, const int32_t *a, const int32_t *b, int32_t *dst, int32_t n) {
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t vr;
        if (op == APL_OP_ADD) vr = wasm_i32x4_add(va, vb);
        else if (op == APL_OP_SUB) vr = wasm_i32x4_sub(va, vb);
        else if (op == APL_OP_MUL) vr = wasm_i32x4_mul(va, vb);
        else if (op == APL_OP_MIN) vr = wasm_i32x4_min(va, vb);
        else vr = wasm_i32x4_max(va, vb);
        wasm_v128_store(&dst[i], vr);
    }
    for (; i < n; i++) {
        if (op == APL_OP_ADD) dst[i] = a[i] + b[i];
        else if (op == APL_OP_SUB) dst[i] = a[i] - b[i];
        else if (op == APL_OP_MUL) dst[i] = a[i] * b[i];
        else if (op == APL_OP_MIN) dst[i] = a[i] < b[i] ? a[i] : b[i];
        else dst[i] = a[i] > b[i] ? a[i] : b[i];
    }
}

static inline void apl_binop_f64_simd(int32_t op, const double *a, const double *b, double *dst, int32_t n) {
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t vr;
        if (op == APL_OP_ADD) vr = wasm_f64x2_add(va, vb);
        else if (op == APL_OP_SUB) vr = wasm_f64x2_sub(va, vb);
        else if (op == APL_OP_MUL) vr = wasm_f64x2_mul(va, vb);
        else if (op == APL_OP_MIN) vr = wasm_f64x2_min(va, vb);
        else vr = wasm_f64x2_max(va, vb);
        wasm_v128_store(&dst[i], vr);
    }
    for (; i < n; i++) {
        if (op == APL_OP_ADD) dst[i] = a[i] + b[i];
        else if (op == APL_OP_SUB) dst[i] = a[i] - b[i];
        else if (op == APL_OP_MUL) dst[i] = a[i] * b[i];
        else if (op == APL_OP_MIN) dst[i] = a[i] < b[i] ? a[i] : b[i];
        else dst[i] = a[i] > b[i] ? a[i] : b[i];
    }
}

static inline int32_t apl_fold_i32_simd(int32_t op, const int32_t *src, int32_t n) {
    if (n <= 0) return 0;
    int32_t init = (op == APL_OP_MUL) ? 1 : (op == APL_OP_MIN ? 0x7fffffff : (op == APL_OP_MAX ? (-0x7fffffff - 1) : 0));
    v128_t acc = wasm_i32x4_splat(init);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(&src[i]);
        if (op == APL_OP_ADD) acc = wasm_i32x4_add(acc, v);
        else if (op == APL_OP_MUL) acc = wasm_i32x4_mul(acc, v);
        else if (op == APL_OP_MIN) acc = wasm_i32x4_min(acc, v);
        else acc = wasm_i32x4_max(acc, v);
    }
    int32_t l0 = wasm_i32x4_extract_lane(acc, 0);
    int32_t l1 = wasm_i32x4_extract_lane(acc, 1);
    int32_t l2 = wasm_i32x4_extract_lane(acc, 2);
    int32_t l3 = wasm_i32x4_extract_lane(acc, 3);
    int32_t res = l0;
    int32_t lanes[3] = { l1, l2, l3 };
    for (int k = 0; k < 3; k++) {
        if (op == APL_OP_ADD) res += lanes[k];
        else if (op == APL_OP_MUL) res *= lanes[k];
        else if (op == APL_OP_MIN) { if (lanes[k] < res) res = lanes[k]; }
        else { if (lanes[k] > res) res = lanes[k]; }
    }
    for (; i < n; i++) {
        if (op == APL_OP_ADD) res += src[i];
        else if (op == APL_OP_MUL) res *= src[i];
        else if (op == APL_OP_MIN) { if (src[i] < res) res = src[i]; }
        else { if (src[i] > res) res = src[i]; }
    }
    return res;
}

static inline double apl_fold_f64_simd(int32_t op, const double *src, int32_t n) {
    if (n <= 0) return 0.0;
    double init = (op == APL_OP_MUL) ? 1.0 : (op == APL_OP_MIN ? 1e300 : (op == APL_OP_MAX ? -1e300 : 0.0));
    v128_t acc = wasm_f64x2_splat(init);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t v = wasm_v128_load(&src[i]);
        if (op == APL_OP_ADD) acc = wasm_f64x2_add(acc, v);
        else if (op == APL_OP_MUL) acc = wasm_f64x2_mul(acc, v);
        else if (op == APL_OP_MIN) acc = wasm_f64x2_min(acc, v);
        else acc = wasm_f64x2_max(acc, v);
    }
    double r0 = wasm_f64x2_extract_lane(acc, 0);
    double r1 = wasm_f64x2_extract_lane(acc, 1);
    double res;
    if (op == APL_OP_ADD) res = r0 + r1;
    else if (op == APL_OP_MUL) res = r0 * r1;
    else if (op == APL_OP_MIN) res = (r0 < r1 ? r0 : r1);
    else res = (r0 > r1 ? r0 : r1);

    for (; i < n; i++) {
        if (op == APL_OP_ADD) res += src[i];
        else if (op == APL_OP_MUL) res *= src[i];
        else if (op == APL_OP_MIN) { if (src[i] < res) res = src[i]; }
        else { if (src[i] > res) res = src[i]; }
    }
    return res;
}

static inline void apl_scan_f64_simd(int32_t op, const double *src, double *dst, int32_t n) {
    if (n <= 0) return;
    double acc = src[0];
    dst[0] = acc;
    for (int32_t i = 1; i < n; i++) {
        if (op == APL_OP_ADD) acc += src[i];
        else if (op == APL_OP_MUL) acc *= src[i];
        else if (op == APL_OP_MIN) { if (src[i] < acc) acc = src[i]; }
        else { if (src[i] > acc) acc = src[i]; }
        dst[i] = acc;
    }
}

static inline void apl_scan_i32_simd(int32_t op, const int32_t *src, int32_t *dst, int32_t n) {
    if (n <= 0) return;
    int32_t acc = src[0];
    dst[0] = acc;
    for (int32_t i = 1; i < n; i++) {
        if (op == APL_OP_ADD) acc += src[i];
        else if (op == APL_OP_MUL) acc *= src[i];
        else if (op == APL_OP_MIN) { if (src[i] < acc) acc = src[i]; }
        else { if (src[i] > acc) acc = src[i]; }
        dst[i] = acc;
    }
}

static inline void apl_matmul_f64_simd(const double *A, const double *B, double *C, int32_t M, int32_t K, int32_t N) {
    for (int32_t i = 0; i < M; i++) {
        for (int32_t j = 0; j < N; j++) {
            C[i * N + j] = 0.0;
        }
        for (int32_t k = 0; k < K; k++) {
            v128_t va = wasm_f64x2_splat(A[i * K + k]);
            const double *brow = &B[k * N];
            double *crow = &C[i * N];
            int32_t j = 0;
            for (; j + 2 <= N; j += 2) {
                v128_t vb = wasm_v128_load(&brow[j]);
                v128_t vc = wasm_v128_load(&crow[j]);
                vc = wasm_f64x2_add(vc, wasm_f64x2_mul(va, vb));
                wasm_v128_store(&crow[j], vc);
            }
            for (; j < N; j++) {
                crow[j] += A[i * K + k] * brow[j];
            }
        }
    }
}

#endif
