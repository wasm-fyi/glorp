#include "interval_skiplist.h"
#include <wasm_simd128.h>

/*
 * Batch-filter and score stabbed interval IDs using Wasm 3.0 relaxed-SIMD.
 * All relaxed-SIMD operands use canonical 0/-1 comparison masks, swizzle indices
 * masked to [0..15], and signed i7x16 query weights in [0..63] so V8 and
 * Wasmtime produce identical bit-exact results.
 */
uint64_t isl_simd_score_stabbed(
    const IntervalSkipList *isl,
    const int32_t *stabbed_ids,
    uint32_t n,
    int32_t min_weight,
    int32_t max_weight,
    const int8_t query_weights[16]) {
    const v128_t v_minw = wasm_i32x4_splat(min_weight);
    const v128_t v_maxw = wasm_i32x4_splat(max_weight);
    const v128_t v_zero = wasm_i32x4_splat(0);
    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_qwt = wasm_v128_load(query_weights);
    const v128_t v_perm_mask = wasm_i8x16_splat(0x0F);
    const v128_t v_perm_base = wasm_i8x16_const(3, 7, 11, 15, 2, 6, 10, 14, 1, 5, 9, 13, 0, 4, 8, 12);

    v128_t acc_dot = wasm_i32x4_splat(0x13579BDF);
    uint64_t match_count = 0;
    uint64_t weight_sum = 0;

    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        const IslIntervalMeta *m0 = &isl->intervals[stabbed_ids[i]];
        const IslIntervalMeta *m1 = &isl->intervals[stabbed_ids[i + 1]];
        const IslIntervalMeta *m2 = &isl->intervals[stabbed_ids[i + 2]];
        const IslIntervalMeta *m3 = &isl->intervals[stabbed_ids[i + 3]];

        v128_t vw = wasm_i32x4_make(m0->weight, m1->weight, m2->weight, m3->weight);
        v128_t ge_min = wasm_i32x4_ge(vw, v_minw);
        v128_t le_max = wasm_i32x4_le(vw, v_maxw);
        v128_t in_range = wasm_v128_and(ge_min, le_max);

        /* Canonical 0/-1 mask selection via relaxed_laneselect */
        v128_t sel_w = wasm_i32x4_relaxed_laneselect(vw, v_zero, in_range);
        v128_t sel_c = wasm_i32x4_relaxed_laneselect(v_one, v_zero, in_range);

        match_count += (uint32_t)wasm_i32x4_extract_lane(sel_c, 0) +
                       (uint32_t)wasm_i32x4_extract_lane(sel_c, 1) +
                       (uint32_t)wasm_i32x4_extract_lane(sel_c, 2) +
                       (uint32_t)wasm_i32x4_extract_lane(sel_c, 3);
        weight_sum += (uint64_t)(uint32_t)wasm_i32x4_extract_lane(sel_w, 0) +
                      (uint64_t)(uint32_t)wasm_i32x4_extract_lane(sel_w, 1) +
                      (uint64_t)(uint32_t)wasm_i32x4_extract_lane(sel_w, 2) +
                      (uint64_t)(uint32_t)wasm_i32x4_extract_lane(sel_w, 3);

        /* Permute and dot-score each matched interval's 16-byte tag */
        const IslIntervalMeta *ms[4] = { m0, m1, m2, m3 };
        for (int k = 0; k < 4; k++) {
            v128_t tag = wasm_v128_load(ms[k]->tag);
            v128_t idx = wasm_v128_and(wasm_i8x16_add(v_perm_base, tag), v_perm_mask);
            v128_t swz = wasm_i8x16_relaxed_swizzle(tag, idx);
            v128_t zero_vec = wasm_i32x4_splat(0);
            int32_t mask_k = 0;
            if (k == 0) mask_k = wasm_i32x4_extract_lane(in_range, 0);
            else if (k == 1) mask_k = wasm_i32x4_extract_lane(in_range, 1);
            else if (k == 2) mask_k = wasm_i32x4_extract_lane(in_range, 2);
            else mask_k = wasm_i32x4_extract_lane(in_range, 3);
            v128_t lane_mask = wasm_i32x4_splat(mask_k);
            v128_t masked_swz = wasm_i8x16_relaxed_laneselect(swz, zero_vec, lane_mask);
            acc_dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(masked_swz, v_qwt, acc_dot);
        }
    }

    for (; i < n; i++) {
        const IslIntervalMeta *m = &isl->intervals[stabbed_ids[i]];
        if (m->weight >= min_weight && m->weight <= max_weight) {
            match_count++;
            weight_sum += (uint64_t)(uint32_t)m->weight;
            int32_t s = 0;
            for (int j = 0; j < 16; j++) {
                s += (int32_t)(int8_t)m->tag[j] * (int32_t)query_weights[j];
            }
            acc_dot = wasm_i32x4_add(acc_dot, wasm_i32x4_splat(s));
        }
    }

    uint64_t dot_mix =
        ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_dot, 0) << 32) ^
        ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_dot, 1) * 0x9e3779b97f4a7c15ULL) ^
        ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_dot, 2) << 13) ^
        (uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_dot, 3);

    return (match_count << 40) ^ (weight_sum * 0x100000001b3ULL) ^ dot_mix;
}
