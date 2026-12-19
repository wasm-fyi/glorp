#include "obmc_blender.hpp"
#include <math.h>
#include <wasm_simd128.h>

ObmcBlender::ObmcBlender() {
    const float pi = 3.14159265358979323846f;
    // Construct normalized 2D raised-cosine overlap masks across 8x8 block pixels
    for (int y = 0; y < 8; ++y) {
        // Vertical overlap tapers smoothly near top (y=0..2) and bottom (y=5..7)
        float fy = (static_cast<float>(y) + 0.5f) / 8.0f;
        float wy_n = (y < 4) ? 0.25f * (1.0f + cosf(pi * (static_cast<float>(y) + 0.5f) / 4.0f)) : 0.0f;
        float wy_s = (y >= 4) ? 0.25f * (1.0f + cosf(pi * (7.5f - static_cast<float>(y)) / 4.0f)) : 0.0f;

        for (int x = 0; x < 8; ++x) {
            float wx_w = (x < 4) ? 0.25f * (1.0f + cosf(pi * (static_cast<float>(x) + 0.5f) / 4.0f)) : 0.0f;
            float wx_e = (x >= 4) ? 0.25f * (1.0f + cosf(pi * (7.5f - static_cast<float>(x)) / 4.0f)) : 0.0f;

            // Core raised-cosine window envelope
            float hann = 0.5f * (1.0f - cosf(2.0f * pi * fy)) *
                         0.5f * (1.0f - cosf(2.0f * pi * (static_cast<float>(x) + 0.5f) / 8.0f));
            float wc = 0.42f + 0.58f * hann;
            float wn = wy_n * 0.55f;
            float ws = wy_s * 0.55f;
            float ww = wx_w * 0.55f;
            float we = wx_e * 0.55f;
            float inv_sum = 1.0f / (wc + wn + ws + ww + we);

            int idx = y * 8 + x;
            masks_.w_center[idx] = wc * inv_sum;
            masks_.w_north[idx]  = wn * inv_sum;
            masks_.w_south[idx]  = ws * inv_sum;
            masks_.w_west[idx]   = ww * inv_sum;
            masks_.w_east[idx]   = we * inv_sum;
        }
    }
}

int64_t ObmcBlender::blend_frame(
    const uint8_t *ref_luma,
    const uint8_t *cur_luma,
    const MotionVector *mv_grid,
    uint8_t *mc_out,
    uint8_t *obmc_out
) const {
    alignas(16) float p_c[64], p_n[64], p_s[64], p_w[64], p_e[64];
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_255  = wasm_f32x4_splat(255.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f);

    int64_t mc_sse = 0;
    int64_t obmc_sse = 0;

    for (int by = 0; by < GRID_H; ++by) {
        for (int bx = 0; bx < GRID_W; ++bx) {
            int px = bx * BLK_SIZE;
            int py = by * BLK_SIZE;

            MotionVector mv_c = mv_grid[by * GRID_W + bx];
            MotionVector mv_n = (by > 0)          ? mv_grid[(by - 1) * GRID_W + bx] : mv_c;
            MotionVector mv_s = (by + 1 < GRID_H) ? mv_grid[(by + 1) * GRID_W + bx] : mv_c;
            MotionVector mv_w = (bx > 0)          ? mv_grid[by * GRID_W + (bx - 1)] : mv_c;
            MotionVector mv_e = (bx + 1 < GRID_W) ? mv_grid[by * GRID_W + (bx + 1)] : mv_c;

            sample_halfpel_block_8x8(ref_luma, px, py, mv_c, p_c);
            sample_halfpel_block_8x8(ref_luma, px, py, mv_n, p_n);
            sample_halfpel_block_8x8(ref_luma, px, py, mv_s, p_s);
            sample_halfpel_block_8x8(ref_luma, px, py, mv_w, p_w);
            sample_halfpel_block_8x8(ref_luma, px, py, mv_e, p_e);

            // Blend 8x8 rows in SIMD128 (two f32x4 chunks per row) + explicit saturating float-to-int
            for (int y = 0; y < 8; ++y) {
                int row_off = y * 8;
                int dst_off = (py + y) * VID_W + px;

                for (int c = 0; c < 8; c += 4) {
                    int idx = row_off + c;
                    v128_t vc = wasm_v128_load(p_c + idx);
                    v128_t vn = wasm_v128_load(p_n + idx);
                    v128_t vs = wasm_v128_load(p_s + idx);
                    v128_t vw = wasm_v128_load(p_w + idx);
                    v128_t ve = wasm_v128_load(p_e + idx);

                    v128_t blended = wasm_f32x4_mul(vc, wasm_v128_load(masks_.w_center + idx));
                    blended = wasm_f32x4_add(blended, wasm_f32x4_mul(vn, wasm_v128_load(masks_.w_north + idx)));
                    blended = wasm_f32x4_add(blended, wasm_f32x4_mul(vs, wasm_v128_load(masks_.w_south + idx)));
                    blended = wasm_f32x4_add(blended, wasm_f32x4_mul(vw, wasm_v128_load(masks_.w_west + idx)));
                    blended = wasm_f32x4_add(blended, wasm_f32x4_mul(ve, wasm_v128_load(masks_.w_east + idx)));

                    v128_t obmc_clamped = wasm_f32x4_min(wasm_f32x4_max(wasm_f32x4_add(blended, v_half), v_zero), v_255);
                    v128_t mc_clamped   = wasm_f32x4_min(wasm_f32x4_max(wasm_f32x4_add(vc, v_half), v_zero), v_255);

                    v128_t i_obmc = wasm_i32x4_trunc_sat_f32x4(obmc_clamped);
                    v128_t i_mc   = wasm_i32x4_trunc_sat_f32x4(mc_clamped);

                    int32_t ob_arr[4], mc_arr[4];
                    wasm_v128_store(ob_arr, i_obmc);
                    wasm_v128_store(mc_arr, i_mc);

                    for (int k = 0; k < 4; ++k) {
                        uint8_t cur_px = cur_luma[dst_off + c + k];
                        uint8_t mc_px = static_cast<uint8_t>(mc_arr[k]);
                        uint8_t ob_px = static_cast<uint8_t>(ob_arr[k]);
                        mc_out[dst_off + c + k] = mc_px;
                        obmc_out[dst_off + c + k] = ob_px;

                        int32_t d_mc = static_cast<int32_t>(cur_px) - static_cast<int32_t>(mc_px);
                        int32_t d_ob = static_cast<int32_t>(cur_px) - static_cast<int32_t>(ob_px);
                        mc_sse += static_cast<int64_t>(d_mc * d_mc);
                        obmc_sse += static_cast<int64_t>(d_ob * d_ob);
                    }
                }
            }
        }
    }

    return mc_sse - obmc_sse;
}
