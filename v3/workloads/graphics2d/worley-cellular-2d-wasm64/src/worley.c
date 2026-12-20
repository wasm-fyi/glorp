#include "worley.h"
#include <wasm_simd128.h>

static inline v128_t hash2d_i32x4(v128_t cx, v128_t cy, uint32_t seed) {
    v128_t h = wasm_i32x4_add(
        wasm_i32x4_mul(cx, wasm_i32x4_const_splat(0x27d4eb2du)),
        wasm_i32x4_mul(cy, wasm_i32x4_const_splat(0x165667b1u))
    );
    h = wasm_v128_xor(h, wasm_i32x4_splat((int32_t)seed));
    h = wasm_v128_xor(h, wasm_u32x4_shr(h, 15));
    h = wasm_i32x4_mul(h, wasm_i32x4_const_splat((int32_t)0x85ebca6bu));
    h = wasm_v128_xor(h, wasm_u32x4_shr(h, 13));
    h = wasm_i32x4_mul(h, wasm_i32x4_const_splat((int32_t)0xc2b2ae35u));
    h = wasm_v128_xor(h, wasm_u32x4_shr(h, 16));
    return h;
}

static inline v128_t wrap_period_i32x4(v128_t v, int period) {
    if (period <= 0) return v;
    /* Period is a power of 2 or positive integer; handle general integer wrap */
    int32_t a[4];
    wasm_v128_store(a, v);
    for (int i = 0; i < 4; i++) {
        int32_t m = a[i] % period;
        if (m < 0) m += period;
        a[i] = m;
    }
    return wasm_v128_load(a);
}

void worley_eval_row4(
    float y,
    float x_start,
    float x_step,
    float jitter,
    int period,
    uint32_t seed,
    WorleyMetric metric,
    Worley4 *out
) {
    v128_t px = wasm_f32x4_make(
        x_start,
        x_start + x_step,
        x_start + 2.0f * x_step,
        x_start + 3.0f * x_step
    );
    v128_t py = wasm_f32x4_splat(y);

    v128_t fx0 = wasm_f32x4_floor(px);
    v128_t fy0 = wasm_f32x4_floor(py);
    v128_t frac_x = wasm_f32x4_sub(px, fx0);
    v128_t frac_y = wasm_f32x4_sub(py, fy0);

    v128_t cell_x = wasm_i32x4_trunc_sat_f32x4(fx0);
    v128_t cell_y = wasm_i32x4_trunc_sat_f32x4(fy0);

    v128_t f1 = wasm_f32x4_splat(1e9f);
    v128_t f2 = wasm_f32x4_splat(1e9f);

    const float inv_65535 = 1.0f / 65535.0f;
    v128_t v_scale = wasm_f32x4_splat(jitter * inv_65535);
    v128_t v_base_off = wasm_f32x4_splat(0.5f * (1.0f - jitter));
    v128_t v_mask16 = wasm_i32x4_const_splat(0xFFFF);

    for (int oy = -1; oy <= 1; oy++) {
        v128_t ny = wasm_i32x4_add(cell_y, wasm_i32x4_splat(oy));
        if (period > 0) ny = wrap_period_i32x4(ny, period);
        v128_t v_oy = wasm_f32x4_splat((float)oy);

        for (int ox = -1; ox <= 1; ox++) {
            v128_t nx = wasm_i32x4_add(cell_x, wasm_i32x4_splat(ox));
            if (period > 0) nx = wrap_period_i32x4(nx, period);
            v128_t v_ox = wasm_f32x4_splat((float)ox);

            v128_t h = hash2d_i32x4(nx, ny, seed);
            v128_t hx = wasm_v128_and(h, v_mask16);
            v128_t hy = wasm_u32x4_shr(h, 16);

            v128_t jx = wasm_f32x4_add(wasm_f32x4_mul(wasm_f32x4_convert_i32x4(hx), v_scale), v_base_off);
            v128_t jy = wasm_f32x4_add(wasm_f32x4_mul(wasm_f32x4_convert_i32x4(hy), v_scale), v_base_off);

            v128_t dx = wasm_f32x4_sub(wasm_f32x4_add(v_ox, jx), frac_x);
            v128_t dy = wasm_f32x4_sub(wasm_f32x4_add(v_oy, jy), frac_y);

            v128_t d;
            if (metric == METRIC_EUCLIDEAN) {
                d = wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy));
            } else if (metric == METRIC_MANHATTAN) {
                d = wasm_f32x4_add(wasm_f32x4_abs(dx), wasm_f32x4_abs(dy));
            } else {
                d = wasm_f32x4_max(wasm_f32x4_abs(dx), wasm_f32x4_abs(dy));
            }

            /* Update F1, F2:
               if d < f1: new_f2 = f1, new_f1 = d
               else if d < f2: new_f2 = d */
            v128_t lt_f1 = wasm_f32x4_lt(d, f1);
            v128_t lt_f2 = wasm_f32x4_lt(d, f2);
            f2 = wasm_v128_bitselect(f1, wasm_v128_bitselect(d, f2, lt_f2), lt_f1);
            f1 = wasm_v128_bitselect(d, f1, lt_f1);
        }
    }

    if (metric == METRIC_EUCLIDEAN) {
        f1 = wasm_f32x4_sqrt(f1);
        f2 = wasm_f32x4_sqrt(f2);
    }

    wasm_v128_store(out->f1, f1);
    wasm_v128_store(out->f2, f2);
}

/* Polynomial smooth minimum (Inigo Quilez smin) for rounded cellular membranes */
float worley_smin(float a, float b, float k) {
    float d = a - b;
    if (d < 0.0f) d = -d;
    float h = k - d;
    if (h < 0.0f) h = 0.0f;
    float m = a < b ? a : b;
    return m - (h * h) / (4.0f * k);
}
