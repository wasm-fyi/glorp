#include "ivtc.hpp"
#include <string.h>
#include <wasm_simd128.h>

void split_fields(const uint8_t *frame, uint8_t *top_out, uint8_t *bot_out) {
    for (int fy = 0; fy < FIELD_H; fy++) {
        memcpy(&top_out[fy * FRAME_W], &frame[(2 * fy) * FRAME_W], FRAME_W);
        memcpy(&bot_out[fy * FRAME_W], &frame[(2 * fy + 1) * FRAME_W], FRAME_W);
    }
}

void merge_fields(const uint8_t *top_in, const uint8_t *bot_in, uint8_t *frame_out) {
    for (int fy = 0; fy < FIELD_H; fy++) {
        memcpy(&frame_out[(2 * fy) * FRAME_W], &top_in[fy * FRAME_W], FRAME_W);
        memcpy(&frame_out[(2 * fy + 1) * FRAME_W], &bot_in[fy * FRAME_W], FRAME_W);
    }
}

void deinterlace_field(const uint8_t *top_in, uint8_t *frame_out) {
    for (int fy = 0; fy < FIELD_H; fy++) {
        const uint8_t *r0 = &top_in[fy * FRAME_W];
        const uint8_t *r1 = (fy + 1 < FIELD_H) ? &top_in[(fy + 1) * FRAME_W] : r0;
        memcpy(&frame_out[(2 * fy) * FRAME_W], r0, FRAME_W);
        uint8_t *dst_b = &frame_out[(2 * fy + 1) * FRAME_W];
        for (int x = 0; x < FRAME_W; x += 16) {
            v128_t a = wasm_v128_load(&r0[x]);
            v128_t b = wasm_v128_load(&r1[x]);
            v128_t avg = wasm_u8x16_avgr(a, b);
            wasm_v128_store(&dst_b[x], avg);
        }
    }
}

uint32_t compute_combing_simd(const uint8_t *top_f, const uint8_t *bot_f) {
    /* Vertical spatial-frequency combing detector:
       comb(x, y) = max(0, (t0 - b0)*(t1 - b0) - threshold)
       When top and bottom belong to different time instants, b0 alternates sharply relative
       to both t0 and t1, making (t0 - b0) and (t1 - b0) share the same sign with large product. */
    const v128_t v_zero = wasm_i16x8_splat(0);
    const v128_t v_thresh = wasm_i16x8_splat(256);
    const v128_t v_shift = wasm_i16x8_splat(64); /* scale to keep product in i16 Q15 range */
    uint32_t total = 0;

    for (int fy = 0; fy < FIELD_H - 1; fy++) {
        const uint8_t *pt0 = &top_f[fy * FRAME_W];
        const uint8_t *pb0 = &bot_f[fy * FRAME_W];
        const uint8_t *pt1 = &top_f[(fy + 1) * FRAME_W];
        for (int x = 0; x < FRAME_W; x += 8) {
            v128_t t0 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(&pt0[x]));
            v128_t b0 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(&pb0[x]));
            v128_t t1 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(&pt1[x]));

            v128_t d0 = wasm_i16x8_shl(wasm_i16x8_sub(t0, b0), 6);
            v128_t d1 = wasm_i16x8_shl(wasm_i16x8_sub(t1, b0), 6);
            /* Relaxed Q15 saturating multiply-round for fast combing energy */
            v128_t prod = wasm_i16x8_relaxed_q15mulr(d0, d1);
            v128_t excess = wasm_i16x8_max(v_zero, wasm_i16x8_sub(prod, v_thresh));

            /* Lane-wise accumulate */
            v128_t mask = wasm_i16x8_gt(excess, v_shift);
            v128_t filtered = wasm_i16x8_relaxed_laneselect(excess, v_zero, mask);
            v128_t lo = wasm_u32x4_extend_low_u16x8(filtered);
            v128_t hi = wasm_u32x4_extend_high_u16x8(filtered);
            v128_t s = wasm_i32x4_add(lo, hi);
            total += (uint32_t)wasm_i32x4_extract_lane(s, 0)
                   + (uint32_t)wasm_i32x4_extract_lane(s, 1)
                   + (uint32_t)wasm_i32x4_extract_lane(s, 2)
                   + (uint32_t)wasm_i32x4_extract_lane(s, 3);
        }
    }
    return total >> 4;
}

uint32_t compute_field_sad_simd(const uint8_t *f1, const uint8_t *f2) {
    uint32_t sad = 0;
    for (int i = 0; i < FIELD_BYTES; i += 16) {
        v128_t a = wasm_v128_load(&f1[i]);
        v128_t b = wasm_v128_load(&f2[i]);
        v128_t diff = wasm_u8x16_sub_sat(wasm_u8x16_max(a, b), wasm_u8x16_min(a, b));
        v128_t s16 = wasm_u16x8_extadd_pairwise_u8x16(diff);
        v128_t s32 = wasm_u32x4_extadd_pairwise_u16x8(s16);
        sad += (uint32_t)wasm_i32x4_extract_lane(s32, 0)
             + (uint32_t)wasm_i32x4_extract_lane(s32, 1)
             + (uint32_t)wasm_i32x4_extract_lane(s32, 2)
             + (uint32_t)wasm_i32x4_extract_lane(s32, 3);
    }
    return sad;
}

FieldMetrics analyze_field_pair(const uint8_t *curr_top, const uint8_t *curr_bot,
                                const uint8_t *prev_top, const uint8_t *prev_bot) {
    FieldMetrics m;
    m.comb_curr = compute_combing_simd(curr_top, curr_bot);
    m.comb_prev_top = compute_combing_simd(prev_top, curr_bot);
    m.comb_prev_bot = compute_combing_simd(curr_top, prev_bot);
    m.top_sad = compute_field_sad_simd(curr_top, prev_top);
    m.bot_sad = compute_field_sad_simd(curr_bot, prev_bot);
    return m;
}
