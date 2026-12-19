#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* y[i] += alpha * x[i] using Wasm 3.0 relaxed-SIMD laneselect + simd128 */
void gk_axpy_f64(double *y, const double *x, int len, double alpha) {
    v128_t va = wasm_f64x2_splat(alpha);
    v128_t mask = wasm_i64x2_splat(-1LL);
    v128_t z = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 1 < len; i += 2) {
        v128_t vy = wasm_v128_load(&y[i]);
        v128_t vx = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&x[i]), z, mask);
        v128_t prod = wasm_f64x2_mul(va, vx);
        wasm_v128_store(&y[i], wasm_f64x2_add(vy, prod));
    }
    if (i < len) {
        y[i] += alpha * x[i];
    }
}

/* Apply Givens rotation in-place to two contiguous row vectors r0, r1:
 *   r0'[j] =  c * r0[j] + s * r1[j]
 *   r1'[j] = -s * r0[j] + c * r1[j]
 */
void gk_apply_givens_rows(double *r0, double *r1, int len, double c, double s) {
    v128_t vc = wasm_f64x2_splat(c);
    v128_t vs = wasm_f64x2_splat(s);
    v128_t mask = wasm_i64x2_splat(-1LL);
    v128_t z = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 1 < len; i += 2) {
        v128_t v0 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&r0[i]), z, mask);
        v128_t v1 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&r1[i]), z, mask);
        v128_t n0 = wasm_f64x2_add(wasm_f64x2_mul(vc, v0), wasm_f64x2_mul(vs, v1));
        v128_t n1 = wasm_f64x2_sub(wasm_f64x2_mul(vc, v1), wasm_f64x2_mul(vs, v0));
        wasm_v128_store(&r0[i], n0);
        wasm_v128_store(&r1[i], n1);
    }
    if (i < len) {
        double a0 = r0[i];
        double a1 = r1[i];
        r0[i] = c * a0 + s * a1;
        r1[i] = c * a1 - s * a0;
    }
}

/* Tail-recursive dot product using Wasm 3.0 musttail */
static double dot_tail_rec(const double *a, const double *b, int idx, int len, double acc) {
    if (idx >= len) {
        return acc;
    }
    double next_acc = acc + a[idx] * b[idx];
    __attribute__((musttail)) return dot_tail_rec(a, b, idx + 1, len, next_acc);
}

double gk_dot_tail(const double *a, const double *b, int len) {
    return dot_tail_rec(a, b, 0, len, 0.0);
}

static double norm2_tail_rec(const double *a, int idx, int len, double acc) {
    if (idx >= len) {
        return acc;
    }
    double v = a[idx];
    double next_acc = acc + v * v;
    __attribute__((musttail)) return norm2_tail_rec(a, idx + 1, len, next_acc);
}

double gk_norm2_tail(const double *a, int len) {
    return norm2_tail_rec(a, 0, len, 0.0);
}

uint64_t gk_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

_Noreturn void gk_trap(void) {
    __builtin_trap();
}
