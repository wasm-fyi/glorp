#include "simd_batch.h"
#include <wasm_simd128.h>

// 4-wide Wasm SIMD128 velocity integration (symplectic gravity + damping)
void tgs_simd_integrate_velocities(
    int32_t count,
    float gx_dt,
    float gy_dt,
    float lin_damp_factor,
    float ang_damp_factor,
    const float* inv_mass,
    float* vel_x,
    float* vel_y,
    float* omega
) {
    v128_t v_gx = wasm_f32x4_splat(gx_dt);
    v128_t v_gy = wasm_f32x4_splat(gy_dt);
    v128_t v_ld = wasm_f32x4_splat(lin_damp_factor);
    v128_t v_ad = wasm_f32x4_splat(ang_damp_factor);
    v128_t v_zero = wasm_f32x4_splat(0.0f);

    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t dyn_mask = wasm_f32x4_gt(im, v_zero);

        v128_t vx = wasm_v128_load(vel_x + i);
        v128_t vy = wasm_v128_load(vel_y + i);
        v128_t w  = wasm_v128_load(omega + i);

        v128_t nvx = wasm_f32x4_mul(wasm_f32x4_add(vx, v_gx), v_ld);
        v128_t nvy = wasm_f32x4_mul(wasm_f32x4_add(vy, v_gy), v_ld);
        v128_t nw  = wasm_f32x4_mul(w, v_ad);

        wasm_v128_store(vel_x + i, wasm_v128_bitselect(nvx, vx, dyn_mask));
        wasm_v128_store(vel_y + i, wasm_v128_bitselect(nvy, vy, dyn_mask));
        wasm_v128_store(omega + i, wasm_v128_bitselect(nw,  w,  dyn_mask));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            vel_x[i] = (vel_x[i] + gx_dt) * lin_damp_factor;
            vel_y[i] = (vel_y[i] + gy_dt) * lin_damp_factor;
            omega[i] = omega[i] * ang_damp_factor;
        }
    }
}

// 4-wide Wasm SIMD128 substep position & rotation integration + deltaPos/deltaAngle buffers
void tgs_simd_integrate_positions(
    int32_t count,
    float h,
    const float* inv_mass,
    const float* vel_x,
    const float* vel_y,
    const float* omega,
    float* pos_x,
    float* pos_y,
    float* delta_pos_x,
    float* delta_pos_y,
    float* delta_angle,
    float* rot_c,
    float* rot_s
) {
    v128_t vh = wasm_f32x4_splat(h);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_one = wasm_f32x4_splat(1.0f);
    v128_t v_eps = wasm_f32x4_splat(1e-12f);

    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t dyn_mask = wasm_f32x4_gt(im, v_zero);

        v128_t vx = wasm_v128_load(vel_x + i);
        v128_t vy = wasm_v128_load(vel_y + i);
        v128_t w  = wasm_v128_load(omega + i);

        v128_t dx = wasm_f32x4_mul(vx, vh);
        v128_t dy = wasm_f32x4_mul(vy, vh);
        v128_t da = wasm_f32x4_mul(w,  vh);

        v128_t px = wasm_v128_load(pos_x + i);
        v128_t py = wasm_v128_load(pos_y + i);
        v128_t dpx = wasm_v128_load(delta_pos_x + i);
        v128_t dpy = wasm_v128_load(delta_pos_y + i);
        v128_t dpa = wasm_v128_load(delta_angle + i);

        wasm_v128_store(pos_x + i, wasm_v128_bitselect(wasm_f32x4_add(px, dx), px, dyn_mask));
        wasm_v128_store(pos_y + i, wasm_v128_bitselect(wasm_f32x4_add(py, dy), py, dyn_mask));
        wasm_v128_store(delta_pos_x + i, wasm_v128_bitselect(wasm_f32x4_add(dpx, dx), dpx, dyn_mask));
        wasm_v128_store(delta_pos_y + i, wasm_v128_bitselect(wasm_f32x4_add(dpy, dy), dpy, dyn_mask));
        wasm_v128_store(delta_angle + i, wasm_v128_bitselect(wasm_f32x4_add(dpa, da), dpa, dyn_mask));

        // Integrate unit complex rotor (c, s) with SIMD f32x4.sqrt renormalization
        v128_t c = wasm_v128_load(rot_c + i);
        v128_t s = wasm_v128_load(rot_s + i);
        v128_t nc = wasm_f32x4_sub(c, wasm_f32x4_mul(da, s));
        v128_t ns = wasm_f32x4_add(s, wasm_f32x4_mul(da, c));
        v128_t mag2 = wasm_f32x4_add(wasm_f32x4_mul(nc, nc), wasm_f32x4_mul(ns, ns));
        v128_t inv_mag = wasm_f32x4_div(v_one, wasm_f32x4_sqrt(wasm_f32x4_add(mag2, v_eps)));
        nc = wasm_f32x4_mul(nc, inv_mag);
        ns = wasm_f32x4_mul(ns, inv_mag);

        wasm_v128_store(rot_c + i, wasm_v128_bitselect(nc, c, dyn_mask));
        wasm_v128_store(rot_s + i, wasm_v128_bitselect(ns, s, dyn_mask));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            float dx = vel_x[i] * h;
            float dy = vel_y[i] * h;
            float da = omega[i] * h;
            pos_x[i] += dx;
            pos_y[i] += dy;
            delta_pos_x[i] += dx;
            delta_pos_y[i] += dy;
            delta_angle[i] += da;
            float c = rot_c[i] - da * rot_s[i];
            float s = rot_s[i] + da * rot_c[i];
            float mag = __builtin_sqrtf(c * c + s * s + 1e-12f);
            rot_c[i] = c / mag;
            rot_s[i] = s / mag;
        }
    }
}

// 4-wide Wasm SIMD128 OBB/Circle AABB update
void tgs_simd_compute_aabbs(
    int32_t count,
    const float* pos_x,
    const float* pos_y,
    const float* rot_c,
    const float* rot_s,
    const float* half_w,
    const float* half_h,
    float* aabb_min_x,
    float* aabb_min_y,
    float* aabb_max_x,
    float* aabb_max_y
) {
    v128_t margin = wasm_f32x4_splat(0.03f);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t px = wasm_v128_load(pos_x + i);
        v128_t py = wasm_v128_load(pos_y + i);
        v128_t ac = wasm_f32x4_abs(wasm_v128_load(rot_c + i));
        v128_t as = wasm_f32x4_abs(wasm_v128_load(rot_s + i));
        v128_t hw = wasm_v128_load(half_w + i);
        v128_t hh = wasm_v128_load(half_h + i);

        v128_t ex = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(ac, hw), wasm_f32x4_mul(as, hh)), margin);
        v128_t ey = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(as, hw), wasm_f32x4_mul(ac, hh)), margin);

        wasm_v128_store(aabb_min_x + i, wasm_f32x4_sub(px, ex));
        wasm_v128_store(aabb_max_x + i, wasm_f32x4_add(px, ex));
        wasm_v128_store(aabb_min_y + i, wasm_f32x4_sub(py, ey));
        wasm_v128_store(aabb_max_y + i, wasm_f32x4_add(py, ey));
    }
    for (; i < count; i++) {
        float ac = rot_c[i] < 0.0f ? -rot_c[i] : rot_c[i];
        float as = rot_s[i] < 0.0f ? -rot_s[i] : rot_s[i];
        float ex = ac * half_w[i] + as * half_h[i] + 0.03f;
        float ey = as * half_w[i] + ac * half_h[i] + 0.03f;
        aabb_min_x[i] = pos_x[i] - ex;
        aabb_max_x[i] = pos_x[i] + ex;
        aabb_min_y[i] = pos_y[i] - ey;
        aabb_max_y[i] = pos_y[i] + ey;
    }
}

void tgs_simd_scale_impulses(
    int32_t count,
    float scale,
    float* impulse_n,
    float* impulse_t
) {
    v128_t vs = wasm_f32x4_splat(scale);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        wasm_v128_store(impulse_n + i, wasm_f32x4_mul(wasm_v128_load(impulse_n + i), vs));
        wasm_v128_store(impulse_t + i, wasm_f32x4_mul(wasm_v128_load(impulse_t + i), vs));
    }
    for (; i < count; i++) {
        impulse_n[i] *= scale;
        impulse_t[i] *= scale;
    }
}
