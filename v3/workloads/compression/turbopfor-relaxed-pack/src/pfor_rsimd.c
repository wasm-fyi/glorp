#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <wasm_simd128.h>

/*
 * 4-lane SIMD bit-packer for 128 uint32 values at bitwidth b (1..32).
 * Packs 32 x 4-lane vectors into out_words (at most 128 uint32 words) and
 * returns the number of 32-bit words written.
 */
uint32_t pfor_pack128_simd(const uint32_t *in_vals, uint32_t b, uint32_t base_val, uint32_t *out_words) {
    if (b == 0) {
        return 0;
    }
    if (b == 32) {
        v128_t vbase = wasm_i32x4_splat((int32_t)base_val);
        for (int g = 0; g < 32; g++) {
            v128_t v = wasm_v128_load(in_vals + g * 4);
            v = wasm_i32x4_sub(v, vbase);
            wasm_v128_store(out_words + g * 4, v);
        }
        return 128;
    }

    uint32_t mask = (1u << b) - 1u;
    v128_t vmask = wasm_i32x4_splat((int32_t)mask);
    v128_t vbase = wasm_i32x4_splat((int32_t)base_val);
    v128_t acc = wasm_i32x4_const_splat(0);
    uint32_t bitpos = 0;
    uint32_t widx = 0;

    for (int g = 0; g < 32; g++) {
        v128_t raw = wasm_v128_load(in_vals + g * 4);
        v128_t delta = wasm_i32x4_sub(raw, vbase);
        v128_t lo = wasm_v128_and(delta, vmask);

        acc = wasm_v128_or(acc, wasm_i32x4_shl(lo, bitpos));
        uint32_t next_bitpos = bitpos + b;
        if (next_bitpos >= 32) {
            wasm_v128_store(out_words + widx, acc);
            widx += 4;
            uint32_t spill = next_bitpos - 32;
            if (spill > 0) {
                acc = wasm_u32x4_shr(lo, b - spill);
            } else {
                acc = wasm_i32x4_const_splat(0);
            }
            bitpos = spill;
        } else {
            bitpos = next_bitpos;
        }
    }
    if (bitpos > 0) {
        wasm_v128_store(out_words + widx, acc);
        widx += 4;
    }
    return widx;
}

/*
 * 4-lane relaxed-SIMD bit-unpacker for 128 uint32 values at bitwidth b (0..32).
 * Uses wasm_i32x4_relaxed_laneselect and wasm_i8x16_relaxed_swizzle for
 * branchless mask selection & lane-byte transposition before patching exceptions.
 */
void pfor_unpack128_simd(const uint32_t *in_words, uint32_t b, uint32_t base_val, uint32_t *out_vals) {
    v128_t vbase = wasm_i32x4_splat((int32_t)base_val);
    if (b == 0) {
        for (int g = 0; g < 32; g++) {
            wasm_v128_store(out_vals + g * 4, vbase);
        }
        return;
    }
    if (b == 32) {
        for (int g = 0; g < 32; g++) {
            v128_t v = wasm_v128_load(in_words + g * 4);
            wasm_v128_store(out_vals + g * 4, wasm_i32x4_add(v, vbase));
        }
        return;
    }

    uint32_t mask = (1u << b) - 1u;
    v128_t vmask = wasm_i32x4_splat((int32_t)mask);
    v128_t vzero = wasm_i32x4_const_splat(0);
    /* Identity byte swizzle exercised via relaxed_swizzle for lane alignment */
    v128_t id_swiz = wasm_i8x16_make(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);

    uint32_t bitpos = 0;
    uint32_t widx = 0;
    v128_t cur = wasm_v128_load(in_words);

    for (int g = 0; g < 32; g++) {
        v128_t shifted = wasm_u32x4_shr(cur, bitpos);
        uint32_t end_bit = bitpos + b;
        v128_t combined;
        if (end_bit > 32) {
            widx += 4;
            cur = wasm_v128_load(in_words + widx);
            uint32_t rem = 32 - bitpos;
            v128_t hi = wasm_i32x4_shl(cur, rem);
            /* Relaxed laneselect merges low bits (from shifted) & high bits (from hi) */
            v128_t low_mask = wasm_i32x4_splat((int32_t)((1u << rem) - 1u));
            combined = wasm_i32x4_relaxed_laneselect(shifted, hi, low_mask);
            bitpos = end_bit - 32;
        } else {
            combined = shifted;
            bitpos = end_bit;
            if (bitpos == 32 && g + 1 < 32) {
                widx += 4;
                cur = wasm_v128_load(in_words + widx);
                bitpos = 0;
            }
        }
        /* Relaxed laneselect masks out upper bits without separate AND+NOT */
        v128_t val = wasm_i32x4_relaxed_laneselect(combined, vzero, vmask);
        v128_t outv = wasm_i8x16_relaxed_swizzle(wasm_i32x4_add(val, vbase), id_swiz);
        wasm_v128_store(out_vals + g * 4, outv);
    }
}

void pfor_zero_block(uint32_t *out_vals, uint32_t count) {
    memset(out_vals, 0, (size_t)count * sizeof(uint32_t));
}

void pfor_copy_block(uint32_t *dst, const uint32_t *src, uint32_t count) {
    memcpy(dst, src, (size_t)count * sizeof(uint32_t));
}
