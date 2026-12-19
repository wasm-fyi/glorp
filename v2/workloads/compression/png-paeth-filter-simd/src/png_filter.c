#include "png_filter.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <string.h>

static inline uint8_t paeth_predictor(uint8_t a, uint8_t b, uint8_t c) {
    int p = (int)a + (int)b - (int)c;
    int pa = p - (int)a;
    int pb = p - (int)b;
    int pc = p - (int)c;
    if (pa < 0) pa = -pa;
    if (pb < 0) pb = -pb;
    if (pc < 0) pc = -pc;
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

/* Compute PNG SAD heuristic on signed filtered bytes (treated as int8_t) via simd128. */
static uint32_t simd_sad_i8(const uint8_t *buf, size_t len) {
    v128_t acc = wasm_i32x4_splat(0);
    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t abs_v = wasm_i8x16_abs(v);
        /* abs_v has values in [0, 128]; unsigned pairwise widen avoids overflow */
        v128_t sum16 = wasm_u16x8_extadd_pairwise_u8x16(abs_v);
        v128_t sum32 = wasm_u32x4_extadd_pairwise_u16x8(sum16);
        acc = wasm_i32x4_add(acc, sum32);
    }
    uint32_t total = (uint32_t)wasm_i32x4_extract_lane(acc, 0)
                   + (uint32_t)wasm_i32x4_extract_lane(acc, 1)
                   + (uint32_t)wasm_i32x4_extract_lane(acc, 2)
                   + (uint32_t)wasm_i32x4_extract_lane(acc, 3);
    for (; i < len; i++) {
        int8_t s = (int8_t)buf[i];
        total += (uint32_t)(s < 0 ? -(int)s : (int)s);
    }
    return total;
}

/* Apply filter candidates onto candidate scratch buffers using simd128 where vectorizable. */
static void filter_row_sub_simd(const uint8_t *curr, uint8_t *out, size_t row_bytes) {
    for (size_t i = 0; i < 4 && i < row_bytes; i++) {
        out[i] = curr[i];
    }
    size_t i = 4;
    for (; i + 16 <= row_bytes; i += 16) {
        v128_t vc = wasm_v128_load(curr + i);
        v128_t va = wasm_v128_load(curr + i - 4);
        wasm_v128_store(out + i, wasm_i8x16_sub(vc, va));
    }
    for (; i < row_bytes; i++) {
        out[i] = (uint8_t)(curr[i] - curr[i - 4]);
    }
}

static void filter_row_up_simd(const uint8_t *curr, const uint8_t *prev, uint8_t *out, size_t row_bytes) {
    size_t i = 0;
    for (; i + 16 <= row_bytes; i += 16) {
        v128_t vc = wasm_v128_load(curr + i);
        v128_t vb = wasm_v128_load(prev + i);
        wasm_v128_store(out + i, wasm_i8x16_sub(vc, vb));
    }
    for (; i < row_bytes; i++) {
        out[i] = (uint8_t)(curr[i] - prev[i]);
    }
}

static void filter_row_avg_simd(const uint8_t *curr, const uint8_t *prev, uint8_t *out, size_t row_bytes) {
    for (size_t i = 0; i < 4 && i < row_bytes; i++) {
        out[i] = (uint8_t)(curr[i] - (prev[i] >> 1));
    }
    size_t i = 4;
    const v128_t ones = wasm_i8x16_splat(1);
    for (; i + 16 <= row_bytes; i += 16) {
        v128_t vc = wasm_v128_load(curr + i);
        v128_t va = wasm_v128_load(curr + i - 4);
        v128_t vb = wasm_v128_load(prev + i);
        /* floor((a + b) / 2) = u8x16.avgr(a, b) - ((a ^ b) & 1) */
        v128_t avg_ceil = wasm_u8x16_avgr(va, vb);
        v128_t parity = wasm_v128_and(wasm_v128_xor(va, vb), ones);
        v128_t avg_floor = wasm_i8x16_sub(avg_ceil, parity);
        wasm_v128_store(out + i, wasm_i8x16_sub(vc, avg_floor));
    }
    for (; i < row_bytes; i++) {
        uint8_t pred = (uint8_t)(((uint32_t)curr[i - 4] + (uint32_t)prev[i]) >> 1);
        out[i] = (uint8_t)(curr[i] - pred);
    }
}

static void filter_row_paeth_simd(const uint8_t *curr, const uint8_t *prev, uint8_t *out, size_t row_bytes) {
    for (size_t i = 0; i < 4 && i < row_bytes; i++) {
        out[i] = (uint8_t)(curr[i] - prev[i]);
    }
    size_t i = 4;
    for (; i + 16 <= row_bytes; i += 16) {
        /* 16-bit lane Paeth evaluation (8 pixels / 2 chunks of 8 bytes) */
        for (int half = 0; half < 2; half++) {
            size_t off = i + (size_t)(half * 8);
            v128_t va = wasm_u16x8_load8x8(curr + off - 4);
            v128_t vb = wasm_u16x8_load8x8(prev + off);
            v128_t vc = wasm_u16x8_load8x8(prev + off - 4);
            v128_t vp = wasm_i16x8_sub(wasm_i16x8_add(va, vb), vc);
            v128_t pa = wasm_i16x8_abs(wasm_i16x8_sub(vp, va));
            v128_t pb = wasm_i16x8_abs(wasm_i16x8_sub(vp, vb));
            v128_t pc = wasm_i16x8_abs(wasm_i16x8_sub(vp, vc));

            /* Pick a if (pa <= pb && pa <= pc), else b if (pb <= pc), else c */
            v128_t a_le_b = wasm_i16x8_le(pa, pb);
            v128_t a_le_c = wasm_i16x8_le(pa, pc);
            v128_t pick_a = wasm_v128_and(a_le_b, a_le_c);
            v128_t pick_b = wasm_i16x8_le(pb, pc);
            v128_t bc = wasm_v128_bitselect(vb, vc, pick_b);
            v128_t pred16 = wasm_v128_bitselect(va, bc, pick_a);

            v128_t vcurr16 = wasm_u16x8_load8x8(curr + off);
            v128_t diff16 = wasm_i16x8_sub(vcurr16, pred16);
            v128_t packed = wasm_i8x16_shuffle(
                diff16, diff16,
                0, 2, 4, 6, 8, 10, 12, 14,
                0, 2, 4, 6, 8, 10, 12, 14
            );
            wasm_v128_store64_lane(out + off, packed, 0);
        }
    }
    for (; i < row_bytes; i++) {
        uint8_t pred = paeth_predictor(curr[i - 4], prev[i], prev[i - 4]);
        out[i] = (uint8_t)(curr[i] - pred);
    }
}

void png_filter_encode_rgba_simd(
    const uint8_t *rgba,
    uint32_t width,
    uint32_t height,
    uint8_t *filtered_out,
    uint32_t filter_counts[5]
) {
    const size_t row_bytes = (size_t)width * 4u;
    uint8_t *zero_row = (uint8_t *)glorp_calloc(row_bytes, 1);
    uint8_t *cand = (uint8_t *)glorp_malloc(row_bytes * 4u);
    uint8_t *cand_sub = cand;
    uint8_t *cand_up = cand + row_bytes;
    uint8_t *cand_avg = cand + row_bytes * 2u;
    uint8_t *cand_paeth = cand + row_bytes * 3u;

    for (int f = 0; f < 5; f++) filter_counts[f] = 0;

    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *curr = rgba + (size_t)y * row_bytes;
        const uint8_t *prev = (y == 0) ? zero_row : (curr - row_bytes);

        uint32_t best_sad = simd_sad_i8(curr, row_bytes);
        uint8_t best_type = PNG_FILTER_NONE;
        const uint8_t *best_src = curr;

        filter_row_sub_simd(curr, cand_sub, row_bytes);
        uint32_t sad_sub = simd_sad_i8(cand_sub, row_bytes);
        if (sad_sub < best_sad) {
            best_sad = sad_sub;
            best_type = PNG_FILTER_SUB;
            best_src = cand_sub;
        }

        filter_row_up_simd(curr, prev, cand_up, row_bytes);
        uint32_t sad_up = simd_sad_i8(cand_up, row_bytes);
        if (sad_up < best_sad) {
            best_sad = sad_up;
            best_type = PNG_FILTER_UP;
            best_src = cand_up;
        }

        filter_row_avg_simd(curr, prev, cand_avg, row_bytes);
        uint32_t sad_avg = simd_sad_i8(cand_avg, row_bytes);
        if (sad_avg < best_sad) {
            best_sad = sad_avg;
            best_type = PNG_FILTER_AVG;
            best_src = cand_avg;
        }

        filter_row_paeth_simd(curr, prev, cand_paeth, row_bytes);
        uint32_t sad_paeth = simd_sad_i8(cand_paeth, row_bytes);
        if (sad_paeth < best_sad) {
            best_sad = sad_paeth;
            best_type = PNG_FILTER_PAETH;
            best_src = cand_paeth;
        }

        uint8_t *dst = filtered_out + (size_t)y * (row_bytes + 1u);
        dst[0] = best_type;
        memcpy(dst + 1, best_src, row_bytes);
        filter_counts[best_type]++;
    }

    glorp_free(cand);
    glorp_free(zero_row);
}

int png_filter_decode_rgba_simd(
    const uint8_t *filtered_in,
    uint32_t width,
    uint32_t height,
    uint8_t *rgba_out
) {
    const size_t row_bytes = (size_t)width * 4u;
    uint8_t *zero_row = (uint8_t *)glorp_calloc(row_bytes, 1);

    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *src = filtered_in + (size_t)y * (row_bytes + 1u);
        uint8_t ftype = src[0];
        const uint8_t *in_row = src + 1;
        uint8_t *out_row = rgba_out + (size_t)y * row_bytes;
        const uint8_t *prev = (y == 0) ? zero_row : (out_row - row_bytes);

        switch (ftype) {
        case PNG_FILTER_NONE:
            memcpy(out_row, in_row, row_bytes);
            break;

        case PNG_FILTER_SUB: {
            /* 4-byte RGBA prefix-sum per pixel using simd128 32-bit zero-extended pixel chunks */
            v128_t a = wasm_i32x4_splat(0);
            size_t i = 0;
            for (; i + 4 <= row_bytes; i += 4) {
                uint32_t raw;
                memcpy(&raw, in_row + i, 4);
                v128_t x = wasm_i32x4_replace_lane(wasm_i32x4_splat(0), 0, (int32_t)raw);
                a = wasm_i8x16_add(a, x);
                uint32_t out_px = (uint32_t)wasm_i32x4_extract_lane(a, 0);
                memcpy(out_row + i, &out_px, 4);
            }
            for (; i < row_bytes; i++) {
                uint8_t left = (i >= 4) ? out_row[i - 4] : 0;
                out_row[i] = (uint8_t)(in_row[i] + left);
            }
            break;
        }

        case PNG_FILTER_UP: {
            size_t i = 0;
            for (; i + 16 <= row_bytes; i += 16) {
                v128_t vi = wasm_v128_load(in_row + i);
                v128_t vp = wasm_v128_load(prev + i);
                wasm_v128_store(out_row + i, wasm_i8x16_add(vi, vp));
            }
            for (; i < row_bytes; i++) {
                out_row[i] = (uint8_t)(in_row[i] + prev[i]);
            }
            break;
        }

        case PNG_FILTER_AVG: {
            for (size_t i = 0; i < 4 && i < row_bytes; i++) {
                out_row[i] = (uint8_t)(in_row[i] + (prev[i] >> 1));
            }
            for (size_t i = 4; i < row_bytes; i++) {
                uint8_t pred = (uint8_t)(((uint32_t)out_row[i - 4] + (uint32_t)prev[i]) >> 1);
                out_row[i] = (uint8_t)(in_row[i] + pred);
            }
            break;
        }

        case PNG_FILTER_PAETH: {
            for (size_t i = 0; i < 4 && i < row_bytes; i++) {
                out_row[i] = (uint8_t)(in_row[i] + prev[i]);
            }
            for (size_t i = 4; i < row_bytes; i++) {
                uint8_t pred = paeth_predictor(out_row[i - 4], prev[i], prev[i - 4]);
                out_row[i] = (uint8_t)(in_row[i] + pred);
            }
            break;
        }

        default:
            glorp_free(zero_row);
            return -1;
        }
    }

    glorp_free(zero_row);
    return 0;
}
