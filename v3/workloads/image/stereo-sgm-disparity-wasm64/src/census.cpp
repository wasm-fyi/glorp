#include "census.hpp"

#include <wasm_simd128.h>

namespace sgm {

namespace {

inline int clamp_coord(int v, int hi) {
    return v < 0 ? 0 : (v >= hi ? hi - 1 : v);
}

inline int iabs_diff(int a, int b) {
    int d = a - b;
    return d < 0 ? -d : d;
}

} // namespace

void compute_census_5x5(const uint8_t *img, uint32_t *census_out) {
    for (int y = 0; y < IMG_H; ++y) {
        const int ry[5] = {
            clamp_coord(y - 2, IMG_H) * IMG_W,
            clamp_coord(y - 1, IMG_H) * IMG_W,
            y * IMG_W,
            clamp_coord(y + 1, IMG_H) * IMG_W,
            clamp_coord(y + 2, IMG_H) * IMG_W,
        };
        for (int x = 0; x < IMG_W; ++x) {
            const uint8_t center = img[ry[2] + x];
            uint32_t bits = 0u;
            uint32_t bit_idx = 0u;

            if (x >= 2 && x < IMG_W - 2) {
                for (int dy = 0; dy < 5; ++dy) {
                    const uint8_t *row = img + ry[dy] + x - 2;
                    for (int dx = 0; dx < 5; ++dx) {
                        if (dy == 2 && dx == 2) continue;
                        if (row[dx] < center) {
                            bits |= (1u << bit_idx);
                        }
                        ++bit_idx;
                    }
                }
            } else {
                for (int dy = 0; dy < 5; ++dy) {
                    const uint8_t *row = img + ry[dy];
                    for (int dx = -2; dx <= 2; ++dx) {
                        if (dy == 2 && dx == 0) continue;
                        const int cx = clamp_coord(x + dx, IMG_W);
                        if (row[cx] < center) {
                            bits |= (1u << bit_idx);
                        }
                        ++bit_idx;
                    }
                }
            }
            census_out[y * IMG_W + x] = bits;
        }
    }
}

void compute_sobel_x(const uint8_t *img, uint8_t *grad_out) {
    for (int y = 0; y < IMG_H; ++y) {
        const int ym = clamp_coord(y - 1, IMG_H) * IMG_W;
        const int y0 = y * IMG_W;
        const int yp = clamp_coord(y + 1, IMG_H) * IMG_W;
        for (int x = 0; x < IMG_W; ++x) {
            const int xm = clamp_coord(x - 1, IMG_W);
            const int xp = clamp_coord(x + 1, IMG_W);
            int gx = (static_cast<int>(img[ym + xp]) - static_cast<int>(img[ym + xm]))
                   + 2 * (static_cast<int>(img[y0 + xp]) - static_cast<int>(img[y0 + xm]))
                   + (static_cast<int>(img[yp + xp]) - static_cast<int>(img[yp + xm]));
            // Map signed gradient into [0, 255] centered at 128
            int mapped = (gx >> 3) + 128;
            if (mapped < 0) mapped = 0;
            if (mapped > 255) mapped = 255;
            grad_out[y0 + x] = static_cast<uint8_t>(mapped);
        }
    }
}

void build_census_cost_volume(
    const uint32_t *census_left,
    const uint32_t *census_right,
    const uint8_t *grad_left,
    const uint8_t *grad_right,
    uint8_t grad_weight,
    uint8_t *cost_vol) {

    // Constant vector for summing 4 byte popcounts inside each 32-bit lane:
    // After i8x16.popcnt, each byte holds [0..8]. Adding pairs of bytes via shift/mask
    // yields exact 32-bit Hamming distance in [0..24] for 4 disparities at once!
    const v128_t mask_lo16 = wasm_u32x4_splat(0x00FF00FFu);

    for (int y = 0; y < IMG_H; ++y) {
        const uint32_t *cl_row = census_left + y * IMG_W;
        const uint32_t *cr_row = census_right + y * IMG_W;
        const uint8_t *gl_row = grad_left + y * IMG_W;
        const uint8_t *gr_row = grad_right + y * IMG_W;

        for (int x = 0; x < IMG_W; ++x) {
            const uint32_t cl = cl_row[x];
            const int gl = static_cast<int>(gl_row[x]);
            const v128_t v_cl = wasm_u32x4_splat(cl);
            uint8_t *dst = cost_vol + (y * IMG_W + x) * MAX_DISP;

            // Fast SIMD128 path when all MAX_DISP disparities stay within [0, IMG_W-1]
            if (x >= MAX_DISP - 1) {
                for (int d = 0; d < MAX_DISP; d += 4) {
                    // Load 4 reversed right census values: cr[x-d], cr[x-d-1], cr[x-d-2], cr[x-d-3]
                    const v128_t raw = wasm_v128_load(cr_row + (x - d - 3));
                    const v128_t v_cr = wasm_i32x4_shuffle(raw, raw, 3, 2, 1, 0);

                    const v128_t xored = wasm_v128_xor(v_cl, v_cr);
                    const v128_t pc8 = wasm_i8x16_popcnt(xored);

                    // Horizontal byte sum within each 32-bit lane:
                    // step1: sum adjacent bytes into 16-bit halves
                    const v128_t s16 = wasm_i16x8_add(
                        wasm_v128_and(pc8, mask_lo16),
                        wasm_v128_and(wasm_u16x8_shr(pc8, 8), mask_lo16));
                    // step2: sum both 16-bit halves into low 16 bits of each u32 lane
                    const v128_t ham = wasm_i32x4_add(
                        wasm_v128_and(s16, wasm_u32x4_splat(0x0000FFFFu)),
                        wasm_u32x4_shr(s16, 16));

                    const uint32_t h0 = wasm_u32x4_extract_lane(ham, 0);
                    const uint32_t h1 = wasm_u32x4_extract_lane(ham, 1);
                    const uint32_t h2 = wasm_u32x4_extract_lane(ham, 2);
                    const uint32_t h3 = wasm_u32x4_extract_lane(ham, 3);

                    const uint32_t g0 = static_cast<uint32_t>(iabs_diff(gl, gr_row[x - d])) >> 4;
                    const uint32_t g1 = static_cast<uint32_t>(iabs_diff(gl, gr_row[x - d - 1])) >> 4;
                    const uint32_t g2 = static_cast<uint32_t>(iabs_diff(gl, gr_row[x - d - 2])) >> 4;
                    const uint32_t g3 = static_cast<uint32_t>(iabs_diff(gl, gr_row[x - d - 3])) >> 4;

                    dst[d + 0] = static_cast<uint8_t>(h0 + grad_weight * g0);
                    dst[d + 1] = static_cast<uint8_t>(h1 + grad_weight * g1);
                    dst[d + 2] = static_cast<uint8_t>(h2 + grad_weight * g2);
                    dst[d + 3] = static_cast<uint8_t>(h3 + grad_weight * g3);
                }
            } else {
                // Left border pixels where x - d < 0: clamp out-of-bounds right border
                // and add mild border penalty so invalid disparities don't win falsely
                for (int d = 0; d < MAX_DISP; ++d) {
                    const int rx = x - d;
                    if (rx >= 0) {
                        const uint32_t ham = static_cast<uint32_t>(__builtin_popcount(cl ^ cr_row[rx]));
                        const uint32_t gdiff = static_cast<uint32_t>(iabs_diff(gl, gr_row[rx])) >> 4;
                        dst[d] = static_cast<uint8_t>(ham + grad_weight * gdiff);
                    } else {
                        const uint32_t ham = static_cast<uint32_t>(__builtin_popcount(cl ^ cr_row[0]));
                        dst[d] = static_cast<uint8_t>(ham + 8u);
                    }
                }
            }
        }
    }
}

} // namespace sgm
