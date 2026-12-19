#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* Rank-1 symmetric trailing update using Wasm 3.0 relaxed-SIMD:
 * row[j] -= scale * col[j] for j in [0, len)
 */
void ldlt_rank1_row_update(double *row, const double *col, int len, double scale) {
    v128_t neg_s = wasm_f64x2_splat(-scale);
    v128_t mask = wasm_i64x2_splat(-1LL);
    int j = 0;
    for (; j + 1 < len; j += 2) {
        v128_t r = wasm_v128_load(&row[j]);
        v128_t c = wasm_v128_load(&col[j]);
        v128_t masked_c = wasm_i64x2_relaxed_laneselect(c, wasm_f64x2_splat(0.0), mask);
        v128_t prod = wasm_f64x2_mul(neg_s, masked_c);
        wasm_v128_store(&row[j], wasm_f64x2_add(r, prod));
    }
    if (j < len) {
        row[j] -= scale * col[j];
    }
}

/* Rank-2 symmetric trailing update using Wasm 3.0 relaxed-SIMD:
 * row[j] -= l1 * w1[j] + l2 * w2[j] for j in [0, len)
 */
void ldlt_rank2_row_update(
    double *row,
    const double *w1,
    const double *w2,
    int len,
    double l1,
    double l2
) {
    v128_t v_l1 = wasm_f64x2_splat(l1);
    v128_t v_l2 = wasm_f64x2_splat(l2);
    v128_t mask = wasm_i64x2_splat(-1LL);
    int j = 0;
    for (; j + 1 < len; j += 2) {
        v128_t r = wasm_v128_load(&row[j]);
        v128_t c1 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&w1[j]), wasm_f64x2_splat(0.0), mask);
        v128_t c2 = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&w2[j]), wasm_f64x2_splat(0.0), mask);
        v128_t upd = wasm_f64x2_add(wasm_f64x2_mul(v_l1, c1), wasm_f64x2_mul(v_l2, c2));
        wasm_v128_store(&row[j], wasm_f64x2_sub(r, upd));
    }
    if (j < len) {
        row[j] -= l1 * w1[j] + l2 * w2[j];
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

double ldlt_dot_tail(const double *a, const double *b, int len) {
    return dot_tail_rec(a, b, 0, len, 0.0);
}

uint64_t ldlt_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

_Noreturn void ldlt_trap(void) {
    __builtin_trap();
}
