#include "bp128.hpp"
#include <wasm_simd128.h>
#include <string.h>

namespace bp128 {

uint32_t max_delta_bits128(uint32_t init_val, const uint32_t* in128) {
    v128_t prev = wasm_i32x4_splat((int32_t)init_val);
    v128_t acc_or = wasm_i32x4_splat(0);
    for (uint32_t k = 0; k < 32; k++) {
        v128_t cur = wasm_v128_load(in128 + k * 4);
        v128_t delta = wasm_i32x4_sub(cur, prev);
        acc_or = wasm_v128_or(acc_or, delta);
        prev = cur;
    }
    uint32_t lanes[4];
    wasm_v128_store(lanes, acc_or);
    uint32_t combined = lanes[0] | lanes[1] | lanes[2] | lanes[3];
    if (combined == 0) return 0;
    return 32u - (uint32_t)__builtin_clz(combined);
}

uint32_t pack128_d1(uint32_t init_val, const uint32_t* in128, uint32_t bits, uint8_t* out) {
    if (bits == 0) return 0;

    v128_t prev = wasm_i32x4_splat((int32_t)init_val);
    if (bits == 32) {
        for (uint32_t k = 0; k < 32; k++) {
            v128_t cur = wasm_v128_load(in128 + k * 4);
            v128_t delta = wasm_i32x4_sub(cur, prev);
            wasm_v128_store(out + k * 16, delta);
            prev = cur;
        }
        return 32u * 16u;
    }

    v128_t acc = wasm_i32x4_splat(0);
    uint32_t bit_pos = 0;
    uint32_t out_off = 0;

    for (uint32_t k = 0; k < 32; k++) {
        v128_t cur = wasm_v128_load(in128 + k * 4);
        v128_t delta = wasm_i32x4_sub(cur, prev);
        prev = cur;

        acc = wasm_v128_or(acc, wasm_i32x4_shl(delta, bit_pos));
        if (bit_pos + bits >= 32) {
            wasm_v128_store(out + out_off, acc);
            out_off += 16;
            if (bit_pos + bits > 32) {
                acc = wasm_u32x4_shr(delta, 32 - bit_pos);
            } else {
                acc = wasm_i32x4_splat(0);
            }
        }
        bit_pos = (bit_pos + bits) & 31u;
    }
    return out_off;
}

uint32_t unpack128_d1(uint32_t init_val, const uint8_t* in, uint32_t bits, uint32_t* out128) {
    v128_t prev = wasm_i32x4_splat((int32_t)init_val);
    if (bits == 0) {
        for (uint32_t k = 0; k < 32; k++) {
            wasm_v128_store(out128 + k * 4, prev);
        }
        return 0;
    }
    if (bits == 32) {
        for (uint32_t k = 0; k < 32; k++) {
            v128_t delta = wasm_v128_load(in + k * 16);
            prev = wasm_i32x4_add(prev, delta);
            wasm_v128_store(out128 + k * 4, prev);
        }
        return 32u * 16u;
    }

    const uint32_t mask_scalar = (1u << bits) - 1u;
    const v128_t v_mask = wasm_i32x4_splat((int32_t)mask_scalar);
    v128_t cur_word = wasm_v128_load(in);
    uint32_t in_off = 16;
    uint32_t bit_pos = 0;

    for (uint32_t k = 0; k < 32; k++) {
        v128_t delta = wasm_u32x4_shr(cur_word, bit_pos);
        if (bit_pos + bits > 32) {
            v128_t next_word = wasm_v128_load(in + in_off);
            in_off += 16;
            delta = wasm_v128_or(delta, wasm_i32x4_shl(next_word, 32 - bit_pos));
            cur_word = next_word;
        } else if (bit_pos + bits == 32 && k + 1 < 32) {
            cur_word = wasm_v128_load(in + in_off);
            in_off += 16;
        }
        delta = wasm_v128_and(delta, v_mask);
        prev = wasm_i32x4_add(prev, delta);
        wasm_v128_store(out128 + k * 4, prev);
        bit_pos = (bit_pos + bits) & 31u;
    }
    return 16u * bits;
}

uint32_t encode_postings(const uint32_t* postings, uint32_t count, uint8_t* out) {
    uint32_t pos = 0;
    memcpy(out + pos, &count, 4);
    pos += 4;
    if (count == 0) return pos;

    uint32_t init_val = postings[0];
    memcpy(out + pos, &init_val, 4);
    pos += 4;

    uint32_t num_blocks = count / 128u;
    uint32_t prev_init = init_val;

    for (uint32_t b = 0; b < num_blocks; b += 16) {
        uint32_t grp = (num_blocks - b < 16) ? (num_blocks - b) : 16;
        uint8_t* hdr = out + pos;
        memset(hdr, 0, 16);
        pos += 16;

        for (uint32_t j = 0; j < grp; j++) {
            const uint32_t* blk = postings + (b + j) * 128u;
            uint32_t bw = max_delta_bits128(prev_init, blk);
            hdr[j] = (uint8_t)bw;
            pos += pack128_d1(prev_init, blk, bw, out + pos);
            // Vertical D1 uses the 4 lanes of the last vector, so prev_init for next block
            // is carried per-lane or reset to blk[127]. Here we pass blk[127]? Wait:
            // pack128_d1 initializes all 4 lanes to `prev_init`, so blk[124..127] vs splat:
            // Resetting prev_init to `blk[127]` only works if next block uses `blk[127]`?
            // No! pack128_d1 splats `init_val` for k=0! Wait: delta for k=0 is blk[0..3] - init_val!
            // Since postings are sorted ascending, blk[0] >= prev_blk[127], so splatting prev_blk[127]
            // guarantees non-negative deltas for ALL 4 lanes of k=0!
            prev_init = blk[127];
        }
    }
    return pos;
}

uint32_t decode_postings(const uint8_t* in, uint32_t* out_postings) {
    uint32_t pos = 0;
    uint32_t count = 0;
    memcpy(&count, in + pos, 4);
    pos += 4;
    if (count == 0) return 0;

    uint32_t prev_init = 0;
    memcpy(&prev_init, in + pos, 4);
    pos += 4;

    uint32_t num_blocks = count / 128u;
    for (uint32_t b = 0; b < num_blocks; b += 16) {
        uint32_t grp = (num_blocks - b < 16) ? (num_blocks - b) : 16;
        const uint8_t* hdr = in + pos;
        pos += 16;

        for (uint32_t j = 0; j < grp; j++) {
            uint32_t* blk = out_postings + (b + j) * 128u;
            uint32_t bw = hdr[j];
            pos += unpack128_d1(prev_init, in + pos, bw, blk);
            prev_init = blk[127];
        }
    }
    return count;
}

} // namespace bp128
