#include "simd_springs.h"
#include <wasm_simd128.h>

void ms_simd_init_forces(
    int32_t count,
    float gx, float gy, float gz,
    const float* mass,
    float* fx, float* fy, float* fz
) {
    v128_t vgx = wasm_f32x4_splat(gx);
    v128_t vgy = wasm_f32x4_splat(gy);
    v128_t vgz = wasm_f32x4_splat(gz);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vm = wasm_v128_load(mass + i);
        wasm_v128_store(fx + i, wasm_f32x4_mul(vm, vgx));
        wasm_v128_store(fy + i, wasm_f32x4_mul(vm, vgy));
        wasm_v128_store(fz + i, wasm_f32x4_mul(vm, vgz));
    }
    for (; i < count; i++) {
        fx[i] = mass[i] * gx;
        fy[i] = mass[i] * gy;
        fz[i] = mass[i] * gz;
    }
}

void ms_simd_eval_springs(
    int32_t num_springs,
    const int32_t* idx_a,
    const int32_t* idx_b,
    const float* rest_len,
    const float* stiffness,
    const float* damping,
    const float* px, const float* py, const float* pz,
    const float* vx, const float* vy, const float* vz,
    float* fx, float* fy, float* fz
) {
    const v128_t v_eps = wasm_f32x4_splat(1e-8f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);

    int32_t s = 0;
    for (; s + 4 <= num_springs; s += 4) {
        int32_t a0 = idx_a[s], a1 = idx_a[s + 1], a2 = idx_a[s + 2], a3 = idx_a[s + 3];
        int32_t b0 = idx_b[s], b1 = idx_b[s + 1], b2 = idx_b[s + 2], b3 = idx_b[s + 3];

        v128_t pax = wasm_f32x4_make(px[a0], px[a1], px[a2], px[a3]);
        v128_t pay = wasm_f32x4_make(py[a0], py[a1], py[a2], py[a3]);
        v128_t paz = wasm_f32x4_make(pz[a0], pz[a1], pz[a2], pz[a3]);
        v128_t pbx = wasm_f32x4_make(px[b0], px[b1], px[b2], px[b3]);
        v128_t pby = wasm_f32x4_make(py[b0], py[b1], py[b2], py[b3]);
        v128_t pbz = wasm_f32x4_make(pz[b0], pz[b1], pz[b2], pz[b3]);

        v128_t vax = wasm_f32x4_make(vx[a0], vx[a1], vx[a2], vx[a3]);
        v128_t vay = wasm_f32x4_make(vy[a0], vy[a1], vy[a2], vy[a3]);
        v128_t vaz = wasm_f32x4_make(vz[a0], vz[a1], vz[a2], vz[a3]);
        v128_t vbx = wasm_f32x4_make(vx[b0], vx[b1], vx[b2], vx[b3]);
        v128_t vby = wasm_f32x4_make(vy[b0], vy[b1], vy[b2], vy[b3]);
        v128_t vbz = wasm_f32x4_make(vz[b0], vz[b1], vz[b2], vz[b3]);

        v128_t dx = wasm_f32x4_sub(pbx, pax);
        v128_t dy = wasm_f32x4_sub(pby, pay);
        v128_t dz = wasm_f32x4_sub(pbz, paz);

        v128_t dist2 = wasm_f32x4_add(
            wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy)),
            wasm_f32x4_add(wasm_f32x4_mul(dz, dz), v_eps)
        );
        v128_t dist = wasm_f32x4_sqrt(dist2);
        v128_t inv_dist = wasm_f32x4_div(v_one, dist);

        v128_t nx = wasm_f32x4_mul(dx, inv_dist);
        v128_t ny = wasm_f32x4_mul(dy, inv_dist);
        v128_t nz = wasm_f32x4_mul(dz, inv_dist);

        v128_t rvx = wasm_f32x4_sub(vbx, vax);
        v128_t rvy = wasm_f32x4_sub(vby, vay);
        v128_t rvz = wasm_f32x4_sub(vbz, vaz);
        v128_t v_rel = wasm_f32x4_add(
            wasm_f32x4_add(wasm_f32x4_mul(rvx, nx), wasm_f32x4_mul(rvy, ny)),
            wasm_f32x4_mul(rvz, nz)
        );

        v128_t rl = wasm_v128_load(rest_len + s);
        v128_t k = wasm_v128_load(stiffness + s);
        v128_t kd = wasm_v128_load(damping + s);

        v128_t f_mag = wasm_f32x4_add(
            wasm_f32x4_mul(k, wasm_f32x4_sub(dist, rl)),
            wasm_f32x4_mul(kd, v_rel)
        );

        v128_t sfx = wasm_f32x4_mul(f_mag, nx);
        v128_t sfy = wasm_f32x4_mul(f_mag, ny);
        v128_t sfz = wasm_f32x4_mul(f_mag, nz);

        float ax[4], ay[4], az[4];
        wasm_v128_store(ax, sfx);
        wasm_v128_store(ay, sfy);
        wasm_v128_store(az, sfz);

        fx[a0] += ax[0]; fy[a0] += ay[0]; fz[a0] += az[0];
        fx[b0] -= ax[0]; fy[b0] -= ay[0]; fz[b0] -= az[0];
        fx[a1] += ax[1]; fy[a1] += ay[1]; fz[a1] += az[1];
        fx[b1] -= ax[1]; fy[b1] -= ay[1]; fz[b1] -= az[1];
        fx[a2] += ax[2]; fy[a2] += ay[2]; fz[a2] += az[2];
        fx[b2] -= ax[2]; fy[b2] -= ay[2]; fz[b2] -= az[2];
        fx[a3] += ax[3]; fy[a3] += ay[3]; fz[a3] += az[3];
        fx[b3] -= ax[3]; fy[b3] -= ay[3]; fz[b3] -= az[3];
    }

    for (; s < num_springs; s++) {
        int32_t a = idx_a[s];
        int32_t b = idx_b[s];
        float dx = px[b] - px[a];
        float dy = py[b] - py[a];
        float dz = pz[b] - pz[a];
        float dist = __builtin_sqrtf(dx * dx + dy * dy + dz * dz + 1e-8f);
        float inv = 1.0f / dist;
        float nx = dx * inv, ny = dy * inv, nz = dz * inv;
        float v_rel = (vx[b] - vx[a]) * nx + (vy[b] - vy[a]) * ny + (vz[b] - vz[a]) * nz;
        float f_mag = stiffness[s] * (dist - rest_len[s]) + damping[s] * v_rel;
        float sfx = f_mag * nx, sfy = f_mag * ny, sfz = f_mag * nz;
        fx[a] += sfx; fy[a] += sfy; fz[a] += sfz;
        fx[b] -= sfx; fy[b] -= sfy; fz[b] -= sfz;
    }
}

void ms_simd_rk4_stage_prep(
    int32_t count,
    float scale,
    const float* inv_mass,
    const float* p0x, const float* p0y, const float* p0z,
    const float* v0x, const float* v0y, const float* v0z,
    const float* kp_x, const float* kp_y, const float* kp_z,
    const float* kv_x, const float* kv_y, const float* kv_z,
    float* p_out_x, float* p_out_y, float* p_out_z,
    float* v_out_x, float* v_out_y, float* v_out_z
) {
    v128_t vs = wasm_f32x4_splat(scale);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t dyn = wasm_f32x4_gt(im, v_zero);

        v128_t p0_x = wasm_v128_load(p0x + i);
        v128_t p0_y = wasm_v128_load(p0y + i);
        v128_t p0_z = wasm_v128_load(p0z + i);
        v128_t v0_x = wasm_v128_load(v0x + i);
        v128_t v0_y = wasm_v128_load(v0y + i);
        v128_t v0_z = wasm_v128_load(v0z + i);

        v128_t np_x = wasm_f32x4_add(p0_x, wasm_f32x4_mul(vs, wasm_v128_load(kp_x + i)));
        v128_t np_y = wasm_f32x4_add(p0_y, wasm_f32x4_mul(vs, wasm_v128_load(kp_y + i)));
        v128_t np_z = wasm_f32x4_add(p0_z, wasm_f32x4_mul(vs, wasm_v128_load(kp_z + i)));

        v128_t nv_x = wasm_f32x4_add(v0_x, wasm_f32x4_mul(vs, wasm_v128_load(kv_x + i)));
        v128_t nv_y = wasm_f32x4_add(v0_y, wasm_f32x4_mul(vs, wasm_v128_load(kv_y + i)));
        v128_t nv_z = wasm_f32x4_add(v0_z, wasm_f32x4_mul(vs, wasm_v128_load(kv_z + i)));

        wasm_v128_store(p_out_x + i, wasm_v128_bitselect(np_x, p0_x, dyn));
        wasm_v128_store(p_out_y + i, wasm_v128_bitselect(np_y, p0_y, dyn));
        wasm_v128_store(p_out_z + i, wasm_v128_bitselect(np_z, p0_z, dyn));
        wasm_v128_store(v_out_x + i, wasm_v128_bitselect(nv_x, v0_x, dyn));
        wasm_v128_store(v_out_y + i, wasm_v128_bitselect(nv_y, v0_y, dyn));
        wasm_v128_store(v_out_z + i, wasm_v128_bitselect(nv_z, v0_z, dyn));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            p_out_x[i] = p0x[i] + scale * kp_x[i];
            p_out_y[i] = p0y[i] + scale * kp_y[i];
            p_out_z[i] = p0z[i] + scale * kp_z[i];
            v_out_x[i] = v0x[i] + scale * kv_x[i];
            v_out_y[i] = v0y[i] + scale * kv_y[i];
            v_out_z[i] = v0z[i] + scale * kv_z[i];
        } else {
            p_out_x[i] = p0x[i]; p_out_y[i] = p0y[i]; p_out_z[i] = p0z[i];
            v_out_x[i] = v0x[i]; v_out_y[i] = v0y[i]; v_out_z[i] = v0z[i];
        }
    }
}

static inline v128_t rk4_step4(const float* k1, const float* k2, const float* k3, const float* k4, v128_t v_two, v128_t v_dt6) {
    v128_t a = wasm_v128_load(k1);
    v128_t b = wasm_v128_load(k2);
    v128_t c = wasm_v128_load(k3);
    v128_t d = wasm_v128_load(k4);
    v128_t sum = wasm_f32x4_add(
        wasm_f32x4_add(a, d),
        wasm_f32x4_mul(v_two, wasm_f32x4_add(b, c))
    );
    return wasm_f32x4_mul(v_dt6, sum);
}

void ms_simd_rk4_combine(
    int32_t count,
    float dt_sixth,
    const float* inv_mass,
    float* px, float* py, float* pz,
    float* vx, float* vy, float* vz,
    const float* k1p_x, const float* k1p_y, const float* k1p_z,
    const float* k2p_x, const float* k2p_y, const float* k2p_z,
    const float* k3p_x, const float* k3p_y, const float* k3p_z,
    const float* k4p_x, const float* k4p_y, const float* k4p_z,
    const float* k1v_x, const float* k1v_y, const float* k1v_z,
    const float* k2v_x, const float* k2v_y, const float* k2v_z,
    const float* k3v_x, const float* k3v_y, const float* k3v_z,
    const float* k4v_x, const float* k4v_y, const float* k4v_z
) {
    v128_t v_two = wasm_f32x4_splat(2.0f);
    v128_t v_dt6 = wasm_f32x4_splat(dt_sixth);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t im = wasm_v128_load(inv_mass + i);
        v128_t dyn = wasm_f32x4_gt(im, v_zero);

        v128_t p_x = wasm_v128_load(px + i);
        v128_t p_y = wasm_v128_load(py + i);
        v128_t p_z = wasm_v128_load(pz + i);
        v128_t v_x = wasm_v128_load(vx + i);
        v128_t v_y = wasm_v128_load(vy + i);
        v128_t v_z = wasm_v128_load(vz + i);

        v128_t np_x = wasm_f32x4_add(p_x, rk4_step4(k1p_x + i, k2p_x + i, k3p_x + i, k4p_x + i, v_two, v_dt6));
        v128_t np_y = wasm_f32x4_add(p_y, rk4_step4(k1p_y + i, k2p_y + i, k3p_y + i, k4p_y + i, v_two, v_dt6));
        v128_t np_z = wasm_f32x4_add(p_z, rk4_step4(k1p_z + i, k2p_z + i, k3p_z + i, k4p_z + i, v_two, v_dt6));

        v128_t nv_x = wasm_f32x4_add(v_x, rk4_step4(k1v_x + i, k2v_x + i, k3v_x + i, k4v_x + i, v_two, v_dt6));
        v128_t nv_y = wasm_f32x4_add(v_y, rk4_step4(k1v_y + i, k2v_y + i, k3v_y + i, k4v_y + i, v_two, v_dt6));
        v128_t nv_z = wasm_f32x4_add(v_z, rk4_step4(k1v_z + i, k2v_z + i, k3v_z + i, k4v_z + i, v_two, v_dt6));

        wasm_v128_store(px + i, wasm_v128_bitselect(np_x, p_x, dyn));
        wasm_v128_store(py + i, wasm_v128_bitselect(np_y, p_y, dyn));
        wasm_v128_store(pz + i, wasm_v128_bitselect(np_z, p_z, dyn));
        wasm_v128_store(vx + i, wasm_v128_bitselect(nv_x, v_x, dyn));
        wasm_v128_store(vy + i, wasm_v128_bitselect(nv_y, v_y, dyn));
        wasm_v128_store(vz + i, wasm_v128_bitselect(nv_z, v_z, dyn));
    }
    for (; i < count; i++) {
        if (inv_mass[i] > 0.0f) {
            px[i] += dt_sixth * (k1p_x[i] + 2.0f * (k2p_x[i] + k3p_x[i]) + k4p_x[i]);
            py[i] += dt_sixth * (k1p_y[i] + 2.0f * (k2p_y[i] + k3p_y[i]) + k4p_y[i]);
            pz[i] += dt_sixth * (k1p_z[i] + 2.0f * (k2p_z[i] + k3p_z[i]) + k4p_z[i]);
            vx[i] += dt_sixth * (k1v_x[i] + 2.0f * (k2v_x[i] + k3v_x[i]) + k4v_x[i]);
            vy[i] += dt_sixth * (k1v_y[i] + 2.0f * (k2v_y[i] + k3v_y[i]) + k4v_y[i]);
            vz[i] += dt_sixth * (k1v_z[i] + 2.0f * (k2v_z[i] + k3v_z[i]) + k4v_z[i]);
        }
    }
}

uint64_t ms_simd_quantize_hash(
    int32_t count,
    const float* px, const float* py, const float* pz,
    uint64_t seed
) {
    uint64_t h = seed;
    const v128_t scale = wasm_f32x4_splat(16384.0f);
    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t qx = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(px + i), scale));
        v128_t qy = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(py + i), scale));
        v128_t qz = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(pz + i), scale));
        int32_t ax[4], ay[4], az[4];
        wasm_v128_store(ax, qx);
        wasm_v128_store(ay, qy);
        wasm_v128_store(az, qz);
        for (int k = 0; k < 4; k++) {
            uint64_t m = ((uint64_t)(uint32_t)ax[k] << 40) ^ ((uint64_t)(uint32_t)ay[k] << 20) ^ (uint64_t)(uint32_t)az[k];
            h ^= m;
            h *= 1099511628211ULL;
        }
    }
    for (; i < count; i++) {
        int32_t x = (int32_t)(px[i] * 16384.0f);
        int32_t y = (int32_t)(py[i] * 16384.0f);
        int32_t z = (int32_t)(pz[i] * 16384.0f);
        uint64_t m = ((uint64_t)(uint32_t)x << 40) ^ ((uint64_t)(uint32_t)y << 20) ^ (uint64_t)(uint32_t)z;
        h ^= m;
        h *= 1099511628211ULL;
    }
    return h;
}
