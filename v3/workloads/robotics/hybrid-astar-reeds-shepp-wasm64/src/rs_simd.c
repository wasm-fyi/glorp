#include "rs_simd.h"
#include <math.h>
#include <wasm_simd128.h>

int rs_check_clearance_4(
    const float *dist_grid,
    int grid_w,
    int grid_h,
    float inv_res,
    float veh_rad,
    const float *xs,
    const float *ys,
    const float *coss,
    const float *sins,
    float front_off,
    float rear_off
) {
    v128_t vx = wasm_v128_load(xs);
    v128_t vy = wasm_v128_load(ys);
    v128_t vc = wasm_v128_load(coss);
    v128_t vs = wasm_v128_load(sins);

    v128_t v_fo = wasm_f32x4_splat(front_off);
    v128_t v_ro = wasm_f32x4_splat(rear_off);
    v128_t v_ir = wasm_f32x4_splat(inv_res);

    v128_t fx = wasm_f32x4_add(vx, wasm_f32x4_mul(vc, v_fo));
    v128_t fy = wasm_f32x4_add(vy, wasm_f32x4_mul(vs, v_fo));
    v128_t rx = wasm_f32x4_add(vx, wasm_f32x4_mul(vc, v_ro));
    v128_t ry = wasm_f32x4_add(vy, wasm_f32x4_mul(vs, v_ro));

    v128_t gfx = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(fx, v_ir));
    v128_t gfy = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(fy, v_ir));
    v128_t grx = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(rx, v_ir));
    v128_t gry = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(ry, v_ir));

    int32_t fx_i[4], fy_i[4], rx_i[4], ry_i[4];
    wasm_v128_store(fx_i, gfx);
    wasm_v128_store(fy_i, gfy);
    wasm_v128_store(rx_i, grx);
    wasm_v128_store(ry_i, gry);

    int mask = 0;
    for (int lane = 0; lane < 4; ++lane) {
        int x1 = fx_i[lane], y1 = fy_i[lane];
        int x2 = rx_i[lane], y2 = ry_i[lane];
        if (x1 < 0 || x1 >= grid_w || y1 < 0 || y1 >= grid_h) continue;
        if (x2 < 0 || x2 >= grid_w || y2 < 0 || y2 >= grid_h) continue;
        float d1 = dist_grid[y1 * grid_w + x1];
        float d2 = dist_grid[y2 * grid_w + x2];
        if (d1 >= veh_rad && d2 >= veh_rad) {
            mask |= (1 << lane);
        }
    }
    return mask;
}

void rs_eval_lengths_4(
    const float *xs,
    const float *ys,
    const float *phis,
    float *out_lens
) {
    v128_t vx = wasm_v128_load(xs);
    v128_t vy = wasm_v128_load(ys);
    v128_t vp = wasm_v128_load(phis);
    v128_t d2 = wasm_f32x4_add(wasm_f32x4_mul(vx, vx), wasm_f32x4_mul(vy, vy));
    v128_t euclid = wasm_f32x4_sqrt(d2);
    v128_t turn_pen = wasm_f32x4_abs(vp);
    v128_t est = wasm_f32x4_add(euclid, wasm_f32x4_mul(turn_pen, wasm_f32x4_splat(0.6f)));
    wasm_v128_store(out_lens, est);
}
