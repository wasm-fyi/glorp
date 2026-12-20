#include "stereo.h"
#include <wasm_simd128.h>
#include <string.h>

static inline int16_t hmin_i16x8(v128_t v) {
    v128_t s1 = wasm_i16x8_min(v, wasm_i32x4_shuffle(v, v, 2, 3, 0, 1));
    v128_t s2 = wasm_i16x8_min(s1, wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2));
    v128_t s3 = wasm_i16x8_min(s2, wasm_i16x8_shuffle(s2, s2, 1, 0, 3, 2, 5, 4, 7, 6));
    return wasm_i16x8_extract_lane(s3, 0);
}

static void sgm_pass_line(
    const uint8_t *cost_vol,
    uint16_t *agg_cost,
    const uint8_t *img,
    int x0, int y0, int dx, int dy, int steps,
    int p1, int p2_base,
    int16_t *prev_buf,
    int16_t *cur_buf
) {
    // Initialize first pixel along ray
    int p0 = y0 * STEREO_W + x0;
    const uint8_t *c0 = &cost_vol[p0 * MAX_DISP];
    for (int d = 0; d < MAX_DISP; d += 8) {
        v128_t cv = wasm_u16x8_load8x8(&c0[d]);
        wasm_v128_store(&prev_buf[d], cv);
        v128_t av = wasm_v128_load(&agg_cost[p0 * MAX_DISP + d]);
        wasm_v128_store(&agg_cost[p0 * MAX_DISP + d], wasm_i16x8_add(av, cv));
    }

    int prev_luma = (int)img[p0];
    const v128_t vp1 = wasm_i16x8_splat((int16_t)p1);
    const v128_t vinf = wasm_i16x8_splat(16000);

    for (int s = 1; s < steps; s++) {
        int x = x0 + s * dx;
        int y = y0 + s * dy;
        int p = y * STEREO_W + x;
        const uint8_t *cp = &cost_vol[p * MAX_DISP];

        int luma = (int)img[p];
        int grad = luma - prev_luma;
        if (grad < 0) grad = -grad;
        prev_luma = luma;

        int p2 = p2_base / (1 + (grad >> 3));
        if (p2 < p1 + 2) p2 = p1 + 2;

        // Load prev_buf[0..31] into 4 SIMD i16x8 registers (MAX_DISP == 32)
        v128_t r0 = wasm_v128_load(&prev_buf[0]);
        v128_t r1 = wasm_v128_load(&prev_buf[8]);
        v128_t r2 = wasm_v128_load(&prev_buf[16]);
        v128_t r3 = wasm_v128_load(&prev_buf[24]);

        v128_t m01 = wasm_i16x8_min(r0, r1);
        v128_t m23 = wasm_i16x8_min(r2, r3);
        int16_t min_prev = hmin_i16x8(wasm_i16x8_min(m01, m23));

        v128_t vmin_prev = wasm_i16x8_splat(min_prev);
        v128_t vmin_p2 = wasm_i16x8_splat((int16_t)(min_prev + p2));

        // Shift right by 1 lane (d - 1) across 4 registers
        v128_t d_m1_0 = wasm_i16x8_shuffle(vinf, r0, 7, 8, 9, 10, 11, 12, 13, 14);
        v128_t d_m1_1 = wasm_i16x8_shuffle(r0, r1, 7, 8, 9, 10, 11, 12, 13, 14);
        v128_t d_m1_2 = wasm_i16x8_shuffle(r1, r2, 7, 8, 9, 10, 11, 12, 13, 14);
        v128_t d_m1_3 = wasm_i16x8_shuffle(r2, r3, 7, 8, 9, 10, 11, 12, 13, 14);

        // Shift left by 1 lane (d + 1) across 4 registers
        v128_t d_p1_0 = wasm_i16x8_shuffle(r0, r1, 1, 2, 3, 4, 5, 6, 7, 8);
        v128_t d_p1_1 = wasm_i16x8_shuffle(r1, r2, 1, 2, 3, 4, 5, 6, 7, 8);
        v128_t d_p1_2 = wasm_i16x8_shuffle(r2, r3, 1, 2, 3, 4, 5, 6, 7, 8);
        v128_t d_p1_3 = wasm_i16x8_shuffle(r3, vinf, 1, 2, 3, 4, 5, 6, 7, 8);

        v128_t prev_arr[4] = { r0, r1, r2, r3 };
        v128_t dm1_arr[4]  = { d_m1_0, d_m1_1, d_m1_2, d_m1_3 };
        v128_t dp1_arr[4]  = { d_p1_0, d_p1_1, d_p1_2, d_p1_3 };

        for (int k = 0; k < 4; k++) {
            int d = k * 8;
            v128_t c_vec = wasm_u16x8_load8x8(&cp[d]);
            v128_t p1_m = wasm_i16x8_add_sat(dm1_arr[k], vp1);
            v128_t p1_p = wasm_i16x8_add_sat(dp1_arr[k], vp1);
            v128_t best = wasm_i16x8_min(prev_arr[k], vmin_p2);
            best = wasm_i16x8_min(best, wasm_i16x8_min(p1_m, p1_p));

            v128_t l_cur = wasm_i16x8_sub(wasm_i16x8_add(c_vec, best), vmin_prev);
            wasm_v128_store(&cur_buf[d], l_cur);

            v128_t agg = wasm_v128_load(&agg_cost[p * MAX_DISP + d]);
            wasm_v128_store(&agg_cost[p * MAX_DISP + d], wasm_i16x8_add(agg, l_cur));
        }

        // Swap prev_buf <- cur_buf
        for (int k = 0; k < 4; k++) {
            wasm_v128_store(&prev_buf[k * 8], wasm_v128_load(&cur_buf[k * 8]));
        }
    }
}

static void run_ray_dir(
    const StereoFrame *frame, SgmWorkspace *ws,
    int dx, int dy, int p1, int p2_base
) {
    int16_t *prev_buf = ws->line_prev;
    int16_t *cur_buf = ws->line_cur;

    if (dy == 0) {
        int x0 = (dx > 0) ? 0 : (STEREO_W - 1);
        for (int y = 0; y < STEREO_H; y++) {
            sgm_pass_line(ws->cost_vol, ws->agg_cost, frame->left,
                          x0, y, dx, 0, STEREO_W, p1, p2_base, prev_buf, cur_buf);
        }
    } else if (dx == 0) {
        int y0 = (dy > 0) ? 0 : (STEREO_H - 1);
        for (int x = 0; x < STEREO_W; x++) {
            sgm_pass_line(ws->cost_vol, ws->agg_cost, frame->left,
                          x, y0, 0, dy, STEREO_H, p1, p2_base, prev_buf, cur_buf);
        }
    } else {
        // Diagonal rays starting from horizontal edge and vertical edge
        int y_start = (dy > 0) ? 0 : (STEREO_H - 1);
        int x_start = (dx > 0) ? 0 : (STEREO_W - 1);

        for (int x = 0; x < STEREO_W; x++) {
            int sx = (dx > 0) ? (STEREO_W - x) : (x + 1);
            int sy = STEREO_H;
            int steps = sx < sy ? sx : sy;
            sgm_pass_line(ws->cost_vol, ws->agg_cost, frame->left,
                          x, y_start, dx, dy, steps, p1, p2_base, prev_buf, cur_buf);
        }
        for (int y = 1; y < STEREO_H - 1; y++) {
            int y0 = (dy > 0) ? y : (STEREO_H - 1 - y);
            int sx = STEREO_W;
            int sy = (dy > 0) ? (STEREO_H - y0) : (y0 + 1);
            int steps = sx < sy ? sx : sy;
            sgm_pass_line(ws->cost_vol, ws->agg_cost, frame->left,
                          x_start, y0, dx, dy, steps, p1, p2_base, prev_buf, cur_buf);
        }
        // Corner pixel (x_start, y_start + (H-1)*dy) is covered by x-loop
    }
}

void sgm_aggregate_8path_simd(const StereoFrame *frame, SgmWorkspace *ws, int p1, int p2_base) {
    memset(ws->agg_cost, 0, sizeof(uint16_t) * STEREO_PIX * MAX_DISP);

    static const int dirs[8][2] = {
        {  1,  0 },
        { -1,  0 },
        {  0,  1 },
        {  0, -1 },
        {  1,  1 },
        { -1, -1 },
        { -1,  1 },
        {  1, -1 }
    };

    for (int r = 0; r < 8; r++) {
        run_ray_dir(frame, ws, dirs[r][0], dirs[r][1], p1, p2_base);
    }
}
