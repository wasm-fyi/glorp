#include <stdint.h>
#include <wasm_simd128.h>

/* Intersect two 4-variable i32 interval boxes [lo, hi] using SIMD128.
 * Returns 1 if any lane became empty (lo > hi => UNSAT), 0 if feasible. */
int32_t simd_intersect_boxes4(
    int32_t *lo_a, int32_t *hi_a,
    const int32_t *lo_b, const int32_t *hi_b
) {
    v128_t va_lo = wasm_v128_load(lo_a);
    v128_t vb_lo = wasm_v128_load(lo_b);
    v128_t va_hi = wasm_v128_load(hi_a);
    v128_t vb_hi = wasm_v128_load(hi_b);

    v128_t new_lo = wasm_i32x4_max(va_lo, vb_lo);
    v128_t new_hi = wasm_i32x4_min(va_hi, vb_hi);

    wasm_v128_store(lo_a, new_lo);
    wasm_v128_store(hi_a, new_hi);

    v128_t empty = wasm_i32x4_gt(new_lo, new_hi);
    return wasm_v128_any_true(empty) ? 1 : 0;
}
