#include "jfa.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace jfa {

namespace {

// One JFA flooding pass of step `step` from `src` -> `dst`, processing 4 pixels per iteration
// using Wasm 3.0 relaxed-SIMD FMA and relaxed laneselect.
void jfa_step_relaxed(const SeedGrid &src, SeedGrid &dst, int step) {
    const int w = src.width;
    const int h = src.height;
    const v128_t v_zero_to_three = wasm_f32x4_make(0.0f, 1.0f, 2.0f, 3.0f);
    const v128_t v_inf_d2 = wasm_f32x4_splat(INF_DIST2);
    const v128_t v_zero_u32 = wasm_i32x4_splat(0);

    for (int y = 0; y < h; ++y) {
        const v128_t v_py = wasm_f32x4_splat(static_cast<float>(y));
        const int row_off = y * w;

        for (int x = 0; x + 3 < w; x += 4) {
            const int idx = row_off + x;
            const v128_t v_px = wasm_f32x4_add(wasm_f32x4_splat(static_cast<float>(x)), v_zero_to_three);

            v128_t best_sx = wasm_v128_load(&src.sx[idx]);
            v128_t best_sy = wasm_v128_load(&src.sy[idx]);
            v128_t best_id = wasm_v128_load(&src.id[idx]);

            const v128_t has_cur = wasm_i32x4_ne(best_id, v_zero_u32);
            const v128_t cur_dx = wasm_f32x4_sub(v_px, best_sx);
            const v128_t cur_dy = wasm_f32x4_sub(v_py, best_sy);
            const v128_t cur_d2 = wasm_f32x4_relaxed_madd(cur_dx, cur_dx, wasm_f32x4_mul(cur_dy, cur_dy));
            v128_t best_d2 = wasm_i8x16_relaxed_laneselect(cur_d2, v_inf_d2, has_cur);

            for (int oy = -1; oy <= 1; ++oy) {
                const int ny = y + oy * step;
                if (ny < 0 || ny >= h) continue;
                const int n_row = ny * w;

                for (int ox = -1; ox <= 1; ++ox) {
                    if (ox == 0 && oy == 0) continue;
                    const int nx0 = x + ox * step;
                    // Fast aligned/unaligned 4-lane vector path when all 4 neighbors are in-bounds
                    if (nx0 >= 0 && nx0 + 3 < w) {
                        const int n_idx = n_row + nx0;
                        const v128_t cand_sx = wasm_v128_load(&src.sx[n_idx]);
                        const v128_t cand_sy = wasm_v128_load(&src.sy[n_idx]);
                        const v128_t cand_id = wasm_v128_load(&src.id[n_idx]);

                        const v128_t valid = wasm_i32x4_ne(cand_id, v_zero_u32);
                        const v128_t dx = wasm_f32x4_sub(v_px, cand_sx);
                        const v128_t dy = wasm_f32x4_sub(v_py, cand_sy);
                        const v128_t raw_d2 = wasm_f32x4_relaxed_madd(dx, dx, wasm_f32x4_mul(dy, dy));
                        const v128_t cand_d2 = wasm_i8x16_relaxed_laneselect(raw_d2, v_inf_d2, valid);

                        const v128_t better = wasm_f32x4_lt(cand_d2, best_d2);
                        best_d2 = wasm_f32x4_relaxed_min(best_d2, cand_d2);
                        best_sx = wasm_i8x16_relaxed_laneselect(cand_sx, best_sx, better);
                        best_sy = wasm_i8x16_relaxed_laneselect(cand_sy, best_sy, better);
                        best_id = wasm_i8x16_relaxed_laneselect(cand_id, best_id, better);
                    } else {
                        // Border clamping fallback for lanes near horizontal edges
                        float csx[4], csy[4];
                        uint32_t cid[4];
                        for (int k = 0; k < 4; ++k) {
                            const int nkx = nx0 + k;
                            if (nkx >= 0 && nkx < w) {
                                const int n_idx = n_row + nkx;
                                csx[k] = src.sx[n_idx];
                                csy[k] = src.sy[n_idx];
                                cid[k] = src.id[n_idx];
                            } else {
                                csx[k] = INF_COORD;
                                csy[k] = INF_COORD;
                                cid[k] = 0;
                            }
                        }
                        const v128_t cand_sx = wasm_v128_load(csx);
                        const v128_t cand_sy = wasm_v128_load(csy);
                        const v128_t cand_id = wasm_v128_load(cid);
                        const v128_t valid = wasm_i32x4_ne(cand_id, v_zero_u32);
                        const v128_t dx = wasm_f32x4_sub(v_px, cand_sx);
                        const v128_t dy = wasm_f32x4_sub(v_py, cand_sy);
                        const v128_t raw_d2 = wasm_f32x4_relaxed_madd(dx, dx, wasm_f32x4_mul(dy, dy));
                        const v128_t cand_d2 = wasm_i8x16_relaxed_laneselect(raw_d2, v_inf_d2, valid);

                        const v128_t better = wasm_f32x4_lt(cand_d2, best_d2);
                        best_d2 = wasm_f32x4_relaxed_min(best_d2, cand_d2);
                        best_sx = wasm_i8x16_relaxed_laneselect(cand_sx, best_sx, better);
                        best_sy = wasm_i8x16_relaxed_laneselect(cand_sy, best_sy, better);
                        best_id = wasm_i8x16_relaxed_laneselect(cand_id, best_id, better);
                    }
                }
            }

            wasm_v128_store(&dst.sx[idx], best_sx);
            wasm_v128_store(&dst.sy[idx], best_sy);
            wasm_v128_store(&dst.id[idx], best_id);
        }
    }
}

}  // namespace

void run_jfa_relaxed(SeedGrid &ping, SeedGrid &pong, int extra_1_passes) {
    int max_dim = ping.width > ping.height ? ping.width : ping.height;
    int step = 1;
    while (step * 2 < max_dim) step *= 2;

    SeedGrid *cur = &ping;
    SeedGrid *nxt = &pong;

    // 1+JFA prefix pass at step=1 reduces Voronoi errors before exponential jumps
    jfa_step_relaxed(*cur, *nxt, 1);
    {
        SeedGrid *tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    for (; step >= 1; step >>= 1) {
        jfa_step_relaxed(*cur, *nxt, step);
        SeedGrid *tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    for (int i = 0; i < extra_1_passes; ++i) {
        jfa_step_relaxed(*cur, *nxt, 1);
        SeedGrid *tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    if (cur != &ping) {
        copy_seed_grid(ping, *cur);
    }
}

void compute_signed_distance(
    const SeedGrid &nearest,
    const uint8_t *inside_mask,
    float *out_sdf
) {
    const int w = nearest.width;
    const int h = nearest.height;
    const v128_t v_zero_to_three = wasm_f32x4_make(0.0f, 1.0f, 2.0f, 3.0f);
    const v128_t v_neg_one = wasm_f32x4_splat(-1.0f);
    const v128_t v_pos_one = wasm_f32x4_splat(1.0f);
    const v128_t v_max_dist = wasm_f32x4_splat(512.0f);

    for (int y = 0; y < h; ++y) {
        const v128_t v_py = wasm_f32x4_splat(static_cast<float>(y));
        const int row_off = y * w;
        for (int x = 0; x + 3 < w; x += 4) {
            const int idx = row_off + x;
            const v128_t v_px = wasm_f32x4_add(wasm_f32x4_splat(static_cast<float>(x)), v_zero_to_three);
            const v128_t sx = wasm_v128_load(&nearest.sx[idx]);
            const v128_t sy = wasm_v128_load(&nearest.sy[idx]);
            const v128_t dx = wasm_f32x4_sub(v_px, sx);
            const v128_t dy = wasm_f32x4_sub(v_py, sy);
            const v128_t d2 = wasm_f32x4_relaxed_madd(dx, dx, wasm_f32x4_mul(dy, dy));
            const v128_t d = wasm_f32x4_relaxed_min(wasm_f32x4_sqrt(d2), v_max_dist);

            const v128_t m = wasm_i32x4_make(
                inside_mask[idx + 0] ? -1 : 0,
                inside_mask[idx + 1] ? -1 : 0,
                inside_mask[idx + 2] ? -1 : 0,
                inside_mask[idx + 3] ? -1 : 0
            );
            const v128_t sign = wasm_i8x16_relaxed_laneselect(v_pos_one, v_neg_one, m);
            wasm_v128_store(&out_sdf[idx], wasm_f32x4_mul(d, sign));
        }
    }
}

}  // namespace jfa
