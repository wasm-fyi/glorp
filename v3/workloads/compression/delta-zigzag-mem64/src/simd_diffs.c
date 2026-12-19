#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/* Vectorized 64-bit delta-of-delta + relaxed-simd classification helper (wasm64).
 * Computes second-order deltas: dod[i] = (ts[i] - ts[i-1]) - (ts[i-1] - ts[i-2])
 * for aligned pairs and counts small-magnitude residuals using relaxed_laneselect
 * and exact integer relaxed_madd.
 */
uint64_t simd_compute_dod_and_score(const int64_t *ts, int64_t *dod_out, size_t n) {
    if (n < 2) return 0;

    dod_out[0] = ts[0];
    dod_out[1] = ts[1] - ts[0];

    size_t i = 2;
    v128_t small_acc = wasm_i32x4_splat(0);
    v128_t one = wasm_i32x4_splat(1);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t thresh = wasm_i32x4_splat(64);
    v128_t neg_thresh = wasm_i32x4_splat(-64);

    for (; i + 1 < n; i += 2) {
        v128_t cur  = wasm_v128_load(ts + i);
        v128_t prev = wasm_v128_load(ts + i - 1);
        v128_t prev2 = wasm_v128_load(ts + i - 2);

        v128_t d1_cur = wasm_i64x2_sub(cur, prev);
        v128_t d1_prev = wasm_i64x2_sub(prev, prev2);
        v128_t d2 = wasm_i64x2_sub(d1_cur, d1_prev);
        wasm_v128_store(dod_out + i, d2);

        /* Classify whether low 32-bit signed lanes are within [-64, 64] via relaxed_laneselect */
        v128_t lo32 = wasm_i32x4_shuffle(d2, d2, 0, 2, 0, 2);
        v128_t le_hi = wasm_i32x4_le(lo32, thresh);
        v128_t ge_lo = wasm_i32x4_ge(lo32, neg_thresh);
        v128_t in_range = wasm_v128_and(le_hi, ge_lo);
        v128_t inc = wasm_i32x4_relaxed_laneselect(one, zero, in_range);
        small_acc = wasm_i32x4_add(small_acc, inc);
    }

    for (; i < n; i++) {
        int64_t d1_cur = ts[i] - ts[i - 1];
        int64_t d1_prev = ts[i - 1] - ts[i - 2];
        dod_out[i] = d1_cur - d1_prev;
    }

    /* Exact integer dot via f32x4.relaxed_madd */
    v128_t f_acc = wasm_f32x4_convert_i32x4(small_acc);
    v128_t weights = wasm_f32x4_make(1.0f, 1.0f, 0.0f, 0.0f);
    v128_t prod = wasm_f32x4_relaxed_madd(f_acc, weights, wasm_f32x4_splat(0.0f));
    float total = wasm_f32x4_extract_lane(prod, 0) + wasm_f32x4_extract_lane(prod, 1);
    return (uint64_t)total;
}
