#include "sgm_aggregate.hpp"

#include <string.h>
#include <wasm_simd128.h>

namespace sgm {

namespace {

constexpr uint16_t INF_COST = 32000u;

inline uint16_t adaptive_p2(uint8_t i_cur, uint8_t i_prev, uint16_t p1, uint16_t p2) {
    int diff = static_cast<int>(i_cur) - static_cast<int>(i_prev);
    if (diff < 0) diff = -diff;
    int denom = (diff >> 2) + 1;
    uint16_t eff = static_cast<uint16_t>(p2 / denom);
    return (eff <= p1) ? static_cast<uint16_t>(p1 + 1u) : eff;
}

// Compute horizontal minimum of 8 uint16 lanes in a v128_t
inline uint16_t hmin_u16x8(v128_t v) {
    v = wasm_u16x8_min(v, wasm_i8x16_shuffle(v, v, 8, 9, 10, 11, 12, 13, 14, 15, 0, 1, 2, 3, 4, 5, 6, 7));
    v = wasm_u16x8_min(v, wasm_i8x16_shuffle(v, v, 4, 5, 6, 7, 0, 1, 2, 3, 12, 13, 14, 15, 8, 9, 10, 11));
    v = wasm_u16x8_min(v, wasm_i8x16_shuffle(v, v, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13));
    return wasm_u16x8_extract_lane(v, 0);
}

// One SGM DP recurrence step along a single path for all MAX_DISP = 32 disparities using SIMD128:
//   L_cur[d] = C[d] + min(L_prev[d], L_prev[d-1]+P1, L_prev[d+1]+P1, min_prev+P2) - min_prev
// Also accumulates L_cur[d] into agg_dst[d] and returns min_d L_cur[d].
inline uint16_t sgm_dp_step_simd(
    const uint8_t * __restrict__ cost_p,
    const uint16_t * __restrict__ l_prev,
    uint16_t min_prev,
    uint16_t p1,
    uint16_t p2_eff,
    uint16_t * __restrict__ l_cur,
    uint16_t * __restrict__ agg_dst) {

    const v128_t v_p1 = wasm_u16x8_splat(p1);
    const v128_t v_min_prev = wasm_u16x8_splat(min_prev);
    const v128_t v_min_p2 = wasm_u16x8_splat(static_cast<uint16_t>(min_prev + p2_eff));
    const v128_t v_inf = wasm_u16x8_splat(INF_COST);

    // Load all 4 chunks of 8 disparities from l_prev (MAX_DISP == 32)
    const v128_t lp0 = wasm_v128_load(l_prev + 0);
    const v128_t lp1 = wasm_v128_load(l_prev + 8);
    const v128_t lp2 = wasm_v128_load(l_prev + 16);
    const v128_t lp3 = wasm_v128_load(l_prev + 24);

    // Shifted neighbor vectors:
    //   d-1 for chunk k: [last_lane_of_(k-1), lane0..lane6 of k]
    //   d+1 for chunk k: [lane1..lane7 of k, first_lane_of_(k+1)]
    const v128_t lm0 = wasm_i16x8_shuffle(v_inf, lp0, 7, 8, 9, 10, 11, 12, 13, 14);
    const v128_t lm1 = wasm_i16x8_shuffle(lp0, lp1, 7, 8, 9, 10, 11, 12, 13, 14);
    const v128_t lm2 = wasm_i16x8_shuffle(lp1, lp2, 7, 8, 9, 10, 11, 12, 13, 14);
    const v128_t lm3 = wasm_i16x8_shuffle(lp2, lp3, 7, 8, 9, 10, 11, 12, 13, 14);

    const v128_t lr0 = wasm_i16x8_shuffle(lp0, lp1, 1, 2, 3, 4, 5, 6, 7, 8);
    const v128_t lr1 = wasm_i16x8_shuffle(lp1, lp2, 1, 2, 3, 4, 5, 6, 7, 8);
    const v128_t lr2 = wasm_i16x8_shuffle(lp2, lp3, 1, 2, 3, 4, 5, 6, 7, 8);
    const v128_t lr3 = wasm_i16x8_shuffle(lp3, v_inf, 1, 2, 3, 4, 5, 6, 7, 8);

    const v128_t l_arr[4] = { lp0, lp1, lp2, lp3 };
    const v128_t lm_arr[4] = { lm0, lm1, lm2, lm3 };
    const v128_t lr_arr[4] = { lr0, lr1, lr2, lr3 };

    v128_t cur_min_v = v_inf;

    for (int k = 0; k < 4; ++k) {
        const int off = k * 8;
        // Zero-extend 8 uint8 matching costs into u16x8
        const v128_t c_u16 = wasm_u16x8_load8x8(cost_p + off);

        // min(L(d), min(L(d-1)+P1, L(d+1)+P1), min_prev+P2)
        const v128_t adj_min = wasm_u16x8_add_sat(wasm_u16x8_min(lm_arr[k], lr_arr[k]), v_p1);
        const v128_t best_prev = wasm_u16x8_min(wasm_u16x8_min(l_arr[k], adj_min), v_min_p2);

        // Subtract min_prev to keep path cost bounded, then add matching cost C(p, d)
        const v128_t lc = wasm_u16x8_add_sat(c_u16, wasm_u16x8_sub_sat(best_prev, v_min_prev));
        wasm_v128_store(l_cur + off, lc);

        // Accumulate into aggregated cost volume S(p, d)
        const v128_t agg_old = wasm_v128_load(agg_dst + off);
        wasm_v128_store(agg_dst + off, wasm_u16x8_add_sat(agg_old, lc));

        cur_min_v = wasm_u16x8_min(cur_min_v, lc);
    }

    return hmin_u16x8(cur_min_v);
}

// Initialize boundary pixel path cost L_r(p, d) = C(p, d) and accumulate into S(p, d)
inline uint16_t sgm_dp_init_simd(
    const uint8_t * __restrict__ cost_p,
    uint16_t * __restrict__ l_cur,
    uint16_t * __restrict__ agg_dst) {

    v128_t cur_min_v = wasm_u16x8_splat(INF_COST);
    for (int k = 0; k < 4; ++k) {
        const int off = k * 8;
        const v128_t c_u16 = wasm_u16x8_load8x8(cost_p + off);
        wasm_v128_store(l_cur + off, c_u16);
        const v128_t agg_old = wasm_v128_load(agg_dst + off);
        wasm_v128_store(agg_dst + off, wasm_u16x8_add_sat(agg_old, c_u16));
        cur_min_v = wasm_u16x8_min(cur_min_v, c_u16);
    }
    return hmin_u16x8(cur_min_v);
}

} // namespace

void aggregate_sgm_8path(
    const uint8_t *left_img,
    const uint8_t *cost_vol,
    const SgmConfig &cfg,
    uint16_t *agg_vol) {

    constexpr size_t VOL_SIZE = static_cast<size_t>(IMG_W) * IMG_H * MAX_DISP;
    memset(agg_vol, 0, VOL_SIZE * sizeof(uint16_t));

    // Row buffers for the 3 vertical/diagonal directions in each raster sweep:
    //   dir 0: horizontal (only needs single pixel prev)
    //   dir 1: vertical   (needs previous row at x)
    //   dir 2: diag-A     (needs previous row at x - step_x)
    //   dir 3: diag-B     (needs previous row at x + step_x)
    ArenaBuffer<uint16_t> prev_row_v(IMG_W * MAX_DISP);
    ArenaBuffer<uint16_t> curr_row_v(IMG_W * MAX_DISP);
    ArenaBuffer<uint16_t> prev_row_da(IMG_W * MAX_DISP);
    ArenaBuffer<uint16_t> curr_row_da(IMG_W * MAX_DISP);
    ArenaBuffer<uint16_t> prev_row_db(IMG_W * MAX_DISP);
    ArenaBuffer<uint16_t> curr_row_db(IMG_W * MAX_DISP);

    ArenaBuffer<uint16_t> prev_min_v(IMG_W);
    ArenaBuffer<uint16_t> curr_min_v(IMG_W);
    ArenaBuffer<uint16_t> prev_min_da(IMG_W);
    ArenaBuffer<uint16_t> curr_min_da(IMG_W);
    ArenaBuffer<uint16_t> prev_min_db(IMG_W);
    ArenaBuffer<uint16_t> curr_min_db(IMG_W);

    alignas(16) uint16_t h_buf_a[MAX_DISP];
    alignas(16) uint16_t h_buf_b[MAX_DISP];

    // =========================================================================
    // PASS 1 (Forward raster: y = 0..H-1, x = 0..W-1)
    // Aggregates 4 paths:
    //   Path 0: Left -> Right       (+1,  0)
    //   Path 1: Top -> Bottom       ( 0, +1)
    //   Path 2: Top-Left -> Bot-R   (+1, +1)
    //   Path 3: Top-Right -> Bot-L  (-1, +1)
    // =========================================================================
    for (int y = 0; y < IMG_H; ++y) {
        uint16_t *h_prev = h_buf_a;
        uint16_t *h_curr = h_buf_b;
        uint16_t h_min = 0;

        for (int x = 0; x < IMG_W; ++x) {
            const int pix = y * IMG_W + x;
            const uint8_t *cost_p = cost_vol + pix * MAX_DISP;
            uint16_t *agg_p = agg_vol + pix * MAX_DISP;
            const uint8_t i_cur = left_img[pix];

            // Path 0: (+1, 0) from (x - 1, y)
            if (x == 0) {
                h_min = sgm_dp_init_simd(cost_p, h_curr, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix - 1], cfg.p1, cfg.p2);
                h_min = sgm_dp_step_simd(cost_p, h_prev, h_min, cfg.p1, p2, h_curr, agg_p);
            }
            uint16_t *tmp_h = h_prev;
            h_prev = h_curr;
            h_curr = tmp_h;

            // Path 1: (0, +1) from (x, y - 1)
            if (y == 0) {
                curr_min_v[x] = sgm_dp_init_simd(cost_p, curr_row_v.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix - IMG_W], cfg.p1, cfg.p2);
                curr_min_v[x] = sgm_dp_step_simd(
                    cost_p, prev_row_v.data() + x * MAX_DISP, prev_min_v[x],
                    cfg.p1, p2, curr_row_v.data() + x * MAX_DISP, agg_p);
            }

            // Path 2: (+1, +1) from (x - 1, y - 1)
            if (y == 0 || x == 0) {
                curr_min_da[x] = sgm_dp_init_simd(cost_p, curr_row_da.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix - IMG_W - 1], cfg.p1, cfg.p2);
                curr_min_da[x] = sgm_dp_step_simd(
                    cost_p, prev_row_da.data() + (x - 1) * MAX_DISP, prev_min_da[x - 1],
                    cfg.p1, p2, curr_row_da.data() + x * MAX_DISP, agg_p);
            }

            // Path 3: (-1, +1) from (x + 1, y - 1)
            if (y == 0 || x == IMG_W - 1) {
                curr_min_db[x] = sgm_dp_init_simd(cost_p, curr_row_db.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix - IMG_W + 1], cfg.p1, cfg.p2);
                curr_min_db[x] = sgm_dp_step_simd(
                    cost_p, prev_row_db.data() + (x + 1) * MAX_DISP, prev_min_db[x + 1],
                    cfg.p1, p2, curr_row_db.data() + x * MAX_DISP, agg_p);
            }
        }

        // Swap current row buffers into previous row buffers
        memcpy(prev_row_v.data(), curr_row_v.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_row_da.data(), curr_row_da.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_row_db.data(), curr_row_db.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_min_v.data(), curr_min_v.data(), IMG_W * sizeof(uint16_t));
        memcpy(prev_min_da.data(), curr_min_da.data(), IMG_W * sizeof(uint16_t));
        memcpy(prev_min_db.data(), curr_min_db.data(), IMG_W * sizeof(uint16_t));
    }

    // =========================================================================
    // PASS 2 (Backward raster: y = H-1..0, x = W-1..0)
    // Aggregates remaining 4 paths:
    //   Path 4: Right -> Left       (-1,  0)
    //   Path 5: Bottom -> Top       ( 0, -1)
    //   Path 6: Bot-Right -> Top-L  (-1, -1)
    //   Path 7: Bot-Left -> Top-R   (+1, -1)
    // =========================================================================
    for (int y = IMG_H - 1; y >= 0; --y) {
        uint16_t *h_prev = h_buf_a;
        uint16_t *h_curr = h_buf_b;
        uint16_t h_min = 0;

        for (int x = IMG_W - 1; x >= 0; --x) {
            const int pix = y * IMG_W + x;
            const uint8_t *cost_p = cost_vol + pix * MAX_DISP;
            uint16_t *agg_p = agg_vol + pix * MAX_DISP;
            const uint8_t i_cur = left_img[pix];

            // Path 4: (-1, 0) from (x + 1, y)
            if (x == IMG_W - 1) {
                h_min = sgm_dp_init_simd(cost_p, h_curr, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix + 1], cfg.p1, cfg.p2);
                h_min = sgm_dp_step_simd(cost_p, h_prev, h_min, cfg.p1, p2, h_curr, agg_p);
            }
            uint16_t *tmp_h = h_prev;
            h_prev = h_curr;
            h_curr = tmp_h;

            // Path 5: (0, -1) from (x, y + 1)
            if (y == IMG_H - 1) {
                curr_min_v[x] = sgm_dp_init_simd(cost_p, curr_row_v.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix + IMG_W], cfg.p1, cfg.p2);
                curr_min_v[x] = sgm_dp_step_simd(
                    cost_p, prev_row_v.data() + x * MAX_DISP, prev_min_v[x],
                    cfg.p1, p2, curr_row_v.data() + x * MAX_DISP, agg_p);
            }

            // Path 6: (-1, -1) from (x + 1, y + 1)
            if (y == IMG_H - 1 || x == IMG_W - 1) {
                curr_min_da[x] = sgm_dp_init_simd(cost_p, curr_row_da.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix + IMG_W + 1], cfg.p1, cfg.p2);
                curr_min_da[x] = sgm_dp_step_simd(
                    cost_p, prev_row_da.data() + (x + 1) * MAX_DISP, prev_min_da[x + 1],
                    cfg.p1, p2, curr_row_da.data() + x * MAX_DISP, agg_p);
            }

            // Path 7: (+1, -1) from (x - 1, y + 1)
            if (y == IMG_H - 1 || x == 0) {
                curr_min_db[x] = sgm_dp_init_simd(cost_p, curr_row_db.data() + x * MAX_DISP, agg_p);
            } else {
                const uint16_t p2 = adaptive_p2(i_cur, left_img[pix + IMG_W - 1], cfg.p1, cfg.p2);
                curr_min_db[x] = sgm_dp_step_simd(
                    cost_p, prev_row_db.data() + (x - 1) * MAX_DISP, prev_min_db[x - 1],
                    cfg.p1, p2, curr_row_db.data() + x * MAX_DISP, agg_p);
            }
        }

        memcpy(prev_row_v.data(), curr_row_v.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_row_da.data(), curr_row_da.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_row_db.data(), curr_row_db.data(), IMG_W * MAX_DISP * sizeof(uint16_t));
        memcpy(prev_min_v.data(), curr_min_v.data(), IMG_W * sizeof(uint16_t));
        memcpy(prev_min_da.data(), curr_min_da.data(), IMG_W * sizeof(uint16_t));
        memcpy(prev_min_db.data(), curr_min_db.data(), IMG_W * sizeof(uint16_t));
    }
}

} // namespace sgm
