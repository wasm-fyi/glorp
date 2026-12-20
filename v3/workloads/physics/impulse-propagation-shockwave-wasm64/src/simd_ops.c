#include "simd_ops.h"
#include <wasm_simd128.h>

void shock_simd_integrate_vel(
    int32_t count,
    float gy_dt,
    float lin_damp,
    float ang_damp,
    const float* inv_mass,
    float* vel_x,
    float* vel_y,
    float* omega
) {
    v128_t v_gy = wasm_f32x4_splat(gy_dt);
    v128_t v_ld = wasm_f32x4_splat(lin_damp);
    v128_t v_ad = wasm_f32x4_splat(ang_damp);
    v128_t v_zero = wasm_f32x4_splat(0.0f);

    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t mask = wasm_f32x4_gt(im, v_zero);

        v128_t vx = wasm_v128_load(vel_x + i);
        v128_t vy = wasm_v128_load(vel_y + i);
        v128_t w  = wasm_v128_load(omega + i);

        v128_t nvx = wasm_f32x4_mul(vx, v_ld);
        v128_t nvy = wasm_f32x4_mul(wasm_f32x4_add(vy, v_gy), v_ld);
        v128_t nw  = wasm_f32x4_mul(w, v_ad);

        wasm_v128_store(vel_x + i, wasm_v128_bitselect(nvx, vx, mask));
        wasm_v128_store(vel_y + i, wasm_v128_bitselect(nvy, vy, mask));
        wasm_v128_store(omega + i, wasm_v128_bitselect(nw,  w,  mask));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            vel_x[i] *= lin_damp;
            vel_y[i] = (vel_y[i] + gy_dt) * lin_damp;
            omega[i] *= ang_damp;
        }
    }
}

void shock_simd_integrate_pos(
    int32_t count,
    float dt,
    const float* inv_mass,
    const float* vel_x,
    const float* vel_y,
    const float* omega,
    float* pos_x,
    float* pos_y,
    float* rot_c,
    float* rot_s
) {
    v128_t v_dt = wasm_f32x4_splat(dt);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_one = wasm_f32x4_splat(1.0f);

    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t mask = wasm_f32x4_gt(im, v_zero);

        v128_t px = wasm_v128_load(pos_x + i);
        v128_t py = wasm_v128_load(pos_y + i);
        v128_t vx = wasm_v128_load(vel_x + i);
        v128_t vy = wasm_v128_load(vel_y + i);
        v128_t w  = wasm_v128_load(omega + i);
        v128_t c  = wasm_v128_load(rot_c + i);
        v128_t s  = wasm_v128_load(rot_s + i);

        v128_t npx = wasm_f32x4_add(px, wasm_f32x4_mul(vx, v_dt));
        v128_t npy = wasm_f32x4_add(py, wasm_f32x4_mul(vy, v_dt));

        // First-order rotation + fast re-normalization: (c - s*da, s + c*da)
        v128_t da = wasm_f32x4_mul(w, v_dt);
        v128_t nc = wasm_f32x4_sub(c, wasm_f32x4_mul(s, da));
        v128_t ns = wasm_f32x4_add(s, wasm_f32x4_mul(c, da));
        v128_t len = wasm_f32x4_sqrt(wasm_f32x4_add(wasm_f32x4_mul(nc, nc), wasm_f32x4_mul(ns, ns)));
        v128_t inv_len = wasm_f32x4_div(v_one, len);
        nc = wasm_f32x4_mul(nc, inv_len);
        ns = wasm_f32x4_mul(ns, inv_len);

        wasm_v128_store(pos_x + i, wasm_v128_bitselect(npx, px, mask));
        wasm_v128_store(pos_y + i, wasm_v128_bitselect(npy, py, mask));
        wasm_v128_store(rot_c + i, wasm_v128_bitselect(nc,  c,  mask));
        wasm_v128_store(rot_s + i, wasm_v128_bitselect(ns,  s,  mask));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            pos_x[i] += vel_x[i] * dt;
            pos_y[i] += vel_y[i] * dt;
            float da = omega[i] * dt;
            float c = rot_c[i], s = rot_s[i];
            float nc = c - s * da;
            float ns = s + c * da;
            float inv = 1.0f / __builtin_sqrtf(nc * nc + ns * ns);
            rot_c[i] = nc * inv;
            rot_s[i] = ns * inv;
        }
    }
}

void shock_simd_compute_aabbs(
    int32_t count,
    const float* pos_x,
    const float* pos_y,
    const float* rot_c,
    const float* rot_s,
    const float* half_w,
    const float* half_h,
    float* min_x,
    float* min_y,
    float* max_x,
    float* max_y
) {
    v128_t v_pad = wasm_f32x4_splat(0.01f);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t px = wasm_v128_load(pos_x + i);
        v128_t py = wasm_v128_load(pos_y + i);
        v128_t ac = wasm_f32x4_abs(wasm_v128_load(rot_c + i));
        v128_t as = wasm_f32x4_abs(wasm_v128_load(rot_s + i));
        v128_t hw = wasm_v128_load(half_w + i);
        v128_t hh = wasm_v128_load(half_h + i);

        v128_t ex = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(ac, hw), wasm_f32x4_mul(as, hh)), v_pad);
        v128_t ey = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(as, hw), wasm_f32x4_mul(ac, hh)), v_pad);

        wasm_v128_store(min_x + i, wasm_f32x4_sub(px, ex));
        wasm_v128_store(max_x + i, wasm_f32x4_add(px, ex));
        wasm_v128_store(min_y + i, wasm_f32x4_sub(py, ey));
        wasm_v128_store(max_y + i, wasm_f32x4_add(py, ey));
    }
    for (; i < count; i++) {
        float ac = __builtin_fabsf(rot_c[i]);
        float as = __builtin_fabsf(rot_s[i]);
        float ex = ac * half_w[i] + as * half_h[i] + 0.01f;
        float ey = as * half_w[i] + ac * half_h[i] + 0.01f;
        min_x[i] = pos_x[i] - ex;
        max_x[i] = pos_x[i] + ex;
        min_y[i] = pos_y[i] - ey;
        max_y[i] = pos_y[i] + ey;
    }
}
