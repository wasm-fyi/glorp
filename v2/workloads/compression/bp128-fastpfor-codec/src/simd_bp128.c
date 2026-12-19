#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Horizontal 4-lane SIMD128 BP128 bit-packer for 128 uint32 values (32 x 4-lanes).
 * Writes exactly 4 * bit uint32 words to `out`.
 */
void bp128_pack_simd(const uint32_t *in, uint32_t *out, int bit) {
    if (bit <= 0) return;
    if (bit >= 32) {
        for (int k = 0; k < 32; k++) {
            v128_t v = wasm_v128_load(in + k * 4);
            wasm_v128_store(out + k * 4, v);
        }
        return;
    }

    uint32_t mask_s = (1U << bit) - 1U;
    v128_t vmask = wasm_u32x4_splat(mask_s);
    v128_t accum = wasm_i32x4_splat(0);
    int bit_pos = 0;
    int out_idx = 0;

    for (int k = 0; k < 32; k++) {
        v128_t v = wasm_v128_and(wasm_v128_load(in + k * 4), vmask);
        accum = wasm_v128_or(accum, wasm_i32x4_shl(v, (uint32_t)bit_pos));
        if (bit_pos + bit >= 32) {
            wasm_v128_store(out + out_idx, accum);
            out_idx += 4;
            int shift = 32 - bit_pos;
            accum = (shift < 32) ? wasm_u32x4_shr(v, (uint32_t)shift) : wasm_i32x4_splat(0);
            bit_pos = bit_pos + bit - 32;
        } else {
            bit_pos += bit;
        }
    }
    if (bit_pos > 0) {
        wasm_v128_store(out + out_idx, accum);
    }
}

/*
 * Horizontal 4-lane SIMD128 BP128 bit-unpacker for 128 uint32 values.
 * Reads exactly 4 * bit uint32 words from `in`.
 */
void bp128_unpack_simd(const uint32_t *in, uint32_t *out, int bit) {
    if (bit <= 0) {
        v128_t zero = wasm_i32x4_splat(0);
        for (int k = 0; k < 32; k++) {
            wasm_v128_store(out + k * 4, zero);
        }
        return;
    }
    if (bit >= 32) {
        for (int k = 0; k < 32; k++) {
            v128_t v = wasm_v128_load(in + k * 4);
            wasm_v128_store(out + k * 4, v);
        }
        return;
    }

    uint32_t mask_s = (1U << bit) - 1U;
    v128_t vmask = wasm_u32x4_splat(mask_s);
    int in_idx = 0;
    int bit_pos = 0;
    v128_t cur = wasm_v128_load(in);

    for (int k = 0; k < 32; k++) {
        v128_t val = wasm_u32x4_shr(cur, (uint32_t)bit_pos);
        if (bit_pos + bit > 32) {
            in_idx += 4;
            cur = wasm_v128_load(in + in_idx);
            int shift = 32 - bit_pos;
            val = wasm_v128_or(val, wasm_i32x4_shl(cur, (uint32_t)shift));
            bit_pos = bit_pos + bit - 32;
        } else if (bit_pos + bit == 32) {
            if (k + 1 < 32) {
                in_idx += 4;
                cur = wasm_v128_load(in + in_idx);
            }
            bit_pos = 0;
        } else {
            bit_pos += bit;
        }
        wasm_v128_store(out + k * 4, wasm_v128_and(val, vmask));
    }
}

/*
 * SIMD128 4-lane differential delta encoding (stride-4 / Lemire D1 layout).
 */
void bp128_delta_simd(const uint32_t *in, uint32_t *out, int count, uint32_t init_offset) {
    v128_t prev = wasm_u32x4_splat(init_offset);
    int n4 = count & ~3;
    for (int i = 0; i < n4; i += 4) {
        v128_t cur = wasm_v128_load(in + i);
        v128_t prev_shifted = wasm_i32x4_shuffle(prev, cur, 3, 4, 5, 6);
        wasm_v128_store(out + i, wasm_i32x4_sub(cur, prev_shifted));
        prev = cur;
    }
    uint32_t last = (n4 > 0) ? in[n4 - 1] : init_offset;
    for (int i = n4; i < count; i++) {
        out[i] = in[i] - last;
        last = in[i];
    }
}

/*
 * SIMD128 prefix-sum decoder reversing bp128_delta_simd.
 */
void bp128_prefix_sum_simd(const uint32_t *in, uint32_t *out, int count, uint32_t init_offset) {
    v128_t zero = wasm_i32x4_splat(0);
    v128_t running = wasm_u32x4_splat(init_offset);
    int n4 = count & ~3;
    for (int i = 0; i < n4; i += 4) {
        v128_t d = wasm_v128_load(in + i);
        d = wasm_i32x4_add(d, wasm_i32x4_shuffle(zero, d, 0, 4, 5, 6));
        d = wasm_i32x4_add(d, wasm_i32x4_shuffle(zero, d, 0, 1, 4, 5));
        v128_t res = wasm_i32x4_add(d, running);
        wasm_v128_store(out + i, res);
        running = wasm_i32x4_shuffle(res, res, 3, 3, 3, 3);
    }
    uint32_t last = (n4 > 0) ? out[n4 - 1] : init_offset;
    for (int i = n4; i < count; i++) {
        last += in[i];
        out[i] = last;
    }
}
