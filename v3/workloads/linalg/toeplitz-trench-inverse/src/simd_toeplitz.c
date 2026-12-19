#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* Computes one Trench / Gohberg-Semencul border update row:
 *   dst[j] = prev[j - 1] + inv_g * (ui * u[j] - uni * u[n - j])   for j in [1, n)
 * using Wasm 3.0 relaxed-simd + simd128.
 * Notice u_rev[j] = u[n - j] can be pre-reversed into a contiguous buffer for aligned SIMD loads.
 */
void trench_border_row(
    double *dst,
    const double *prev,
    const double *u,
    const double *u_rev,
    int n,
    double c_pos,
    double c_neg
) {
    v128_t vc_pos = wasm_f64x2_splat(c_pos);
    v128_t vc_neg = wasm_f64x2_splat(c_neg);
    v128_t mask = wasm_i64x2_splat(-1LL);
    v128_t z = wasm_f64x2_splat(0.0);

    int j = 1;
    for (; j + 1 < n; j += 2) {
        v128_t vp = wasm_v128_load(&prev[j - 1]);
        v128_t vu = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&u[j]), z, mask);
        v128_t vr = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&u_rev[j]), z, mask);
        v128_t delta = wasm_f64x2_sub(wasm_f64x2_mul(vc_pos, vu), wasm_f64x2_mul(vc_neg, vr));
        wasm_v128_store(&dst[j], wasm_f64x2_add(vp, delta));
    }
    if (j < n) {
        dst[j] = prev[j - 1] + (c_pos * u[j] - c_neg * u_rev[j]);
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

double trench_dot_tail(const double *a, const double *b, int len) {
    return dot_tail_rec(a, b, 0, len, 0.0);
}

uint64_t trench_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

_Noreturn void trench_trap(void) {
    __builtin_trap();
}
