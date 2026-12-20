#include "motion_search.hpp"
#include <math.h>
#include <wasm_simd128.h>
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline int clamp_i(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline uint8_t sat_u8(float v) {
    if (v < 0.0f) return 0;
    if (v > 255.0f) return 255;
    return static_cast<uint8_t>(v + 0.5f);
}

static float eval_scene_luma(float x, float y, float phase) {
    float fbm = stb_perlin_fbm_noise3(x * 0.07f, y * 0.07f, phase, 2.0f, 0.5f, 3);
    float fine = stb_perlin_noise3(x * 0.23f + 3.1f, y * 0.23f - 1.7f, phase * 0.5f, 0, 0, 0);
    float grid = sinf(x * 0.28f) * cosf(y * 0.28f);
    return 128.0f + 56.0f * fbm + 32.0f * fine + 22.0f * grid;
}

void synthesize_motion_pair(uint8_t *ref_luma, uint8_t *cur_luma, int pair_idx) {
    float phase = static_cast<float>(pair_idx) * 0.45f;
    for (int y = 0; y < VID_H; ++y) {
        for (int x = 0; x < VID_W; ++x) {
            float r = eval_scene_luma(static_cast<float>(x), static_cast<float>(y), phase);
            ref_luma[y * VID_W + x] = sat_u8(r);

            // Spatially varying motion field: rotating camera + foreground translating disk
            float cx = static_cast<float>(x) - 64.0f;
            float cy = static_cast<float>(y) - 48.0f;
            float vx = -2.2f + 0.035f * cy;
            float vy =  1.6f - 0.035f * cx;

            float dx_fg = static_cast<float>(x) - 56.0f;
            float dy_fg = static_cast<float>(y) - 44.0f;
            if (dx_fg * dx_fg + dy_fg * dy_fg < 484.0f) {
                vx = 4.2f;
                vy = -2.5f;
            }
            float c = eval_scene_luma(static_cast<float>(x) - vx, static_cast<float>(y) - vy, phase);
            cur_luma[y * VID_W + x] = sat_u8(c);
        }
    }
}

static uint32_t sad_8x8_int(
    const uint8_t *cur_blk,
    const uint8_t *ref_luma,
    int rx,
    int ry
) {
    uint32_t sum = 0;
    for (int j = 0; j < 8; ++j) {
        int sy = clamp_i(ry + j, 0, VID_H - 1);
        const uint8_t *c_row = cur_blk + j * VID_W;
        const uint8_t *r_row = ref_luma + sy * VID_W;

        if (rx >= 0 && rx + 8 <= VID_W) {
            // Load 8 bytes into lower 8 lanes of u16x8 via extend_low_u8x16
            v128_t vc = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(c_row));
            v128_t vr = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(r_row + rx));
            v128_t diff = wasm_i16x8_abs(wasm_i16x8_sub(vc, vr));
            uint16_t lanes[8];
            wasm_v128_store(lanes, diff);
            for (int k = 0; k < 8; ++k) sum += lanes[k];
        } else {
            for (int i = 0; i < 8; ++i) {
                int sx = clamp_i(rx + i, 0, VID_W - 1);
                int d = static_cast<int>(c_row[i]) - static_cast<int>(r_row[sx]);
                sum += static_cast<uint32_t>(d < 0 ? -d : d);
            }
        }
    }
    return sum;
}

void sample_halfpel_block_8x8(
    const uint8_t *ref_luma,
    int blk_x,
    int blk_y,
    MotionVector mv,
    float *out_8x8
) {
    int ix = mv.dx_hp >> 1;
    int iy = mv.dy_hp >> 1;
    int hx = mv.dx_hp & 1;
    int hy = mv.dy_hp & 1;

    int base_x = blk_x + ix;
    int base_y = blk_y + iy;

    for (int j = 0; j < 8; ++j) {
        int y0 = clamp_i(base_y + j, 0, VID_H - 1);
        int y1 = clamp_i(base_y + j + hy, 0, VID_H - 1);
        const uint8_t *row0 = ref_luma + y0 * VID_W;
        const uint8_t *row1 = ref_luma + y1 * VID_W;

        for (int i = 0; i < 8; ++i) {
            int x0 = clamp_i(base_x + i, 0, VID_W - 1);
            int x1 = clamp_i(base_x + i + hx, 0, VID_W - 1);
            if (hx == 0 && hy == 0) {
                out_8x8[j * 8 + i] = static_cast<float>(row0[x0]);
            } else if (hx == 1 && hy == 0) {
                out_8x8[j * 8 + i] = 0.5f * static_cast<float>(row0[x0] + row0[x1]);
            } else if (hx == 0 && hy == 1) {
                out_8x8[j * 8 + i] = 0.5f * static_cast<float>(row0[x0] + row1[x0]);
            } else {
                out_8x8[j * 8 + i] = 0.25f * static_cast<float>(row0[x0] + row0[x1] + row1[x0] + row1[x1]);
            }
        }
    }
}

void estimate_block_motion(
    const uint8_t *ref_luma,
    const uint8_t *cur_luma,
    MotionVector *mv_grid
) {
    float hp_buf[64];

    for (int by = 0; by < GRID_H; ++by) {
        for (int bx = 0; bx < GRID_W; ++bx) {
            int px = bx * BLK_SIZE;
            int py = by * BLK_SIZE;
            const uint8_t *cur_blk = cur_luma + py * VID_W + px;

            // Coarse integer search [-6, +6]
            int best_dx = 0;
            int best_dy = 0;
            uint32_t best_sad = 0xffffffffu;

            for (int dy = -6; dy <= 6; ++dy) {
                for (int dx = -6; dx <= 6; ++dx) {
                    uint32_t sad = sad_8x8_int(cur_blk, ref_luma, px + dx, py + dy);
                    if (sad < best_sad) {
                        best_sad = sad;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }

            // Half-pel refinement in 3x3 neighborhood around (best_dx*2, best_dy*2)
            int best_hx = best_dx * 2;
            int best_hy = best_dy * 2;
            float best_hp_sad = 1e30f;

            for (int oy = -1; oy <= 1; ++oy) {
                for (int ox = -1; ox <= 1; ++ox) {
                    MotionVector cand{
                        static_cast<int16_t>(best_dx * 2 + ox),
                        static_cast<int16_t>(best_dy * 2 + oy)
                    };
                    sample_halfpel_block_8x8(ref_luma, px, py, cand, hp_buf);
                    float sad = 0.0f;
                    for (int j = 0; j < 8; ++j) {
                        for (int i = 0; i < 8; ++i) {
                            float d = static_cast<float>(cur_blk[j * VID_W + i]) - hp_buf[j * 8 + i];
                            sad += fabsf(d);
                        }
                    }
                    if (sad < best_hp_sad) {
                        best_hp_sad = sad;
                        best_hx = cand.dx_hp;
                        best_hy = cand.dy_hp;
                    }
                }
            }

            mv_grid[by * GRID_W + bx] = MotionVector{
                static_cast<int16_t>(best_hx),
                static_cast<int16_t>(best_hy)
            };
        }
    }
}
