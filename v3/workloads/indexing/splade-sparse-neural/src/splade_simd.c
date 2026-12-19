#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Computes max over `count` quantized u8 SPLADE weights using SIMD128 u8x16_max.
 */
uint8_t splade_block_max_simd(const uint8_t *weights, uint32_t count) {
    v128_t vmax = wasm_u8x16_const_splat(0);
    uint32_t i = 0;
    while (i + 16u <= count) {
        v128_t v = wasm_v128_load(weights + i);
        vmax = wasm_u8x16_max(vmax, v);
        i += 16u;
    }
    uint8_t lanes[16];
    wasm_v128_store(lanes, vmax);
    uint8_t m = 0;
    for (uint32_t j = 0; j < 16u; j++) {
        if (lanes[j] > m) m = lanes[j];
    }
    for (; i < count; i++) {
        if (weights[i] > m) m = weights[i];
    }
    return m;
}

/*
 * Computes quantized u8x16 dot product: sum(doc_w[i] * query_w[i]) via SIMD128 widening multiply.
 */
uint32_t splade_quantized_dot_simd(const uint8_t *doc_w, const uint8_t *query_w, uint32_t count) {
    v128_t acc = wasm_i32x4_const_splat(0);
    uint32_t i = 0;
    while (i + 16u <= count) {
        v128_t vd = wasm_v128_load(doc_w + i);
        v128_t vq = wasm_v128_load(query_w + i);

        v128_t d_lo = wasm_u16x8_extend_low_u8x16(vd);
        v128_t q_lo = wasm_u16x8_extend_low_u8x16(vq);
        v128_t d_hi = wasm_u16x8_extend_high_u8x16(vd);
        v128_t q_hi = wasm_u16x8_extend_high_u8x16(vq);

        v128_t prod_lo = wasm_i16x8_mul(d_lo, q_lo);
        v128_t prod_hi = wasm_i16x8_mul(d_hi, q_hi);

        v128_t sum_lo = wasm_i32x4_add(wasm_u32x4_extend_low_u16x8(prod_lo),
                                       wasm_u32x4_extend_high_u16x8(prod_lo));
        v128_t sum_hi = wasm_i32x4_add(wasm_u32x4_extend_low_u16x8(prod_hi),
                                       wasm_u32x4_extend_high_u16x8(prod_hi));

        acc = wasm_i32x4_add(acc, wasm_i32x4_add(sum_lo, sum_hi));
        i += 16u;
    }

    uint32_t total = (uint32_t)wasm_i32x4_extract_lane(acc, 0) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 1) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 2) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 3);
    for (; i < count; i++) {
        total += (uint32_t)doc_w[i] * (uint32_t)query_w[i];
    }
    return total;
}

uint32_t splade_batch_score_u8(const uint8_t *weights, uint32_t count, uint32_t q_weight, uint32_t *out_scores) {
    v128_t vq = wasm_i32x4_splat((int32_t)q_weight);
    uint32_t i = 0;
    uint32_t sum = 0;
    while (i + 4u <= count) {
        v128_t w = wasm_u32x4_make((uint32_t)weights[i], (uint32_t)weights[i + 1],
                                   (uint32_t)weights[i + 2], (uint32_t)weights[i + 3]);
        v128_t prod = wasm_i32x4_mul(w, vq);
        wasm_v128_store(out_scores + i, prod);
        sum += (uint32_t)wasm_i32x4_extract_lane(prod, 0) +
               (uint32_t)wasm_i32x4_extract_lane(prod, 1) +
               (uint32_t)wasm_i32x4_extract_lane(prod, 2) +
               (uint32_t)wasm_i32x4_extract_lane(prod, 3);
        i += 4u;
    }
    for (; i < count; i++) {
        uint32_t s = (uint32_t)weights[i] * q_weight;
        out_scores[i] = s;
        sum += s;
    }
    return sum;
}
