#include "ls_types.h"
#include <wasm_simd128.h>

/* 5th-order Jiang-Peng WENO5 reconstruction of upwind and downwind spatial derivatives */
static inline float weno5_reconstruct(float v1, float v2, float v3, float v4, float v5) {
    const float eps = 1e-6f;
    float a = v1 - 2.0f * v2 + v3;
    float b = v1 - 4.0f * v2 + 3.0f * v3;
    float s0 = (13.0f / 12.0f) * a * a + 0.25f * b * b;

    a = v2 - 2.0f * v3 + v4;
    b = v2 - v4;
    float s1 = (13.0f / 12.0f) * a * a + 0.25f * b * b;

    a = v3 - 2.0f * v4 + v5;
    b = 3.0f * v3 - 4.0f * v4 + v5;
    float s2 = (13.0f / 12.0f) * a * a + 0.25f * b * b;

    float d0 = 0.1f / ((s0 + eps) * (s0 + eps));
    float d1 = 0.6f / ((s1 + eps) * (s1 + eps));
    float d2 = 0.3f / ((s2 + eps) * (s2 + eps));
    float inv_sum = 1.0f / (d0 + d1 + d2);
    float w0 = d0 * inv_sum;
    float w1 = d1 * inv_sum;
    float w2 = d2 * inv_sum;

    float p0 = (2.0f * v1 - 7.0f * v2 + 11.0f * v3) * (1.0f / 6.0f);
    float p1 = (-v2 + 5.0f * v3 + 2.0f * v4) * (1.0f / 6.0f);
    float p2 = (2.0f * v3 + 5.0f * v4 - v5) * (1.0f / 6.0f);
    return w0 * p0 + w1 * p1 + w2 * p2;
}

static inline float sample_phi(const float *f, int32_t x, int32_t y, int32_t z) {
    return f[ls_idx(clamp_i(x, 0, LS_NX - 1), clamp_i(y, 0, LS_NY - 1), clamp_i(z, 0, LS_NZ - 1))];
}

DualDeriv weno5_deriv_x(const float *f, int32_t x, int32_t y, int32_t z) {
    float fm3 = sample_phi(f, x - 3, y, z);
    float fm2 = sample_phi(f, x - 2, y, z);
    float fm1 = sample_phi(f, x - 1, y, z);
    float f0  = sample_phi(f, x,     y, z);
    float fp1 = sample_phi(f, x + 1, y, z);
    float fp2 = sample_phi(f, x + 2, y, z);
    float fp3 = sample_phi(f, x + 3, y, z);

    float d0 = (fm2 - fm3) * LS_INV_DX;
    float d1 = (fm1 - fm2) * LS_INV_DX;
    float d2 = (f0  - fm1) * LS_INV_DX;
    float d3 = (fp1 - f0)  * LS_INV_DX;
    float d4 = (fp2 - fp1) * LS_INV_DX;
    float d5 = (fp3 - fp2) * LS_INV_DX;

    DualDeriv out;
    out.minus_d = weno5_reconstruct(d0, d1, d2, d3, d4);
    out.plus_d  = weno5_reconstruct(d5, d4, d3, d2, d1);
    return out;
}

DualDeriv weno5_deriv_y(const float *f, int32_t x, int32_t y, int32_t z) {
    float fm3 = sample_phi(f, x, y - 3, z);
    float fm2 = sample_phi(f, x, y - 2, z);
    float fm1 = sample_phi(f, x, y - 1, z);
    float f0  = sample_phi(f, x, y,     z);
    float fp1 = sample_phi(f, x, y + 1, z);
    float fp2 = sample_phi(f, x, y + 2, z);
    float fp3 = sample_phi(f, x, y + 3, z);

    float d0 = (fm2 - fm3) * LS_INV_DX;
    float d1 = (fm1 - fm2) * LS_INV_DX;
    float d2 = (f0  - fm1) * LS_INV_DX;
    float d3 = (fp1 - f0)  * LS_INV_DX;
    float d4 = (fp2 - fp1) * LS_INV_DX;
    float d5 = (fp3 - fp2) * LS_INV_DX;

    DualDeriv out;
    out.minus_d = weno5_reconstruct(d0, d1, d2, d3, d4);
    out.plus_d  = weno5_reconstruct(d5, d4, d3, d2, d1);
    return out;
}

DualDeriv weno5_deriv_z(const float *f, int32_t x, int32_t y, int32_t z) {
    float fm3 = sample_phi(f, x, y, z - 3);
    float fm2 = sample_phi(f, x, y, z - 2);
    float fm1 = sample_phi(f, x, y, z - 1);
    float f0  = sample_phi(f, x, y, z);
    float fp1 = sample_phi(f, x, y, z + 1);
    float fp2 = sample_phi(f, x, y, z + 2);
    float fp3 = sample_phi(f, x, y, z + 3);

    float d0 = (fm2 - fm3) * LS_INV_DX;
    float d1 = (fm1 - fm2) * LS_INV_DX;
    float d2 = (f0  - fm1) * LS_INV_DX;
    float d3 = (fp1 - f0)  * LS_INV_DX;
    float d4 = (fp2 - fp1) * LS_INV_DX;
    float d5 = (fp3 - fp2) * LS_INV_DX;

    DualDeriv out;
    out.minus_d = weno5_reconstruct(d0, d1, d2, d3, d4);
    out.plus_d  = weno5_reconstruct(d5, d4, d3, d2, d1);
    return out;
}

static void compute_hj_rhs(const LevelSetGrid *g, const float *phi_in, float *rhs_out) {
    for (int32_t z = 0; z < LS_NZ; z++) {
        for (int32_t y = 0; y < LS_NY; y++) {
            for (int32_t x = 0; x < LS_NX; x++) {
                int32_t idx = ls_idx(x, y, z);
                float u = g->vx[idx];
                float v = g->vy[idx];
                float w = g->vz[idx];

                DualDeriv dx = weno5_deriv_x(phi_in, x, y, z);
                DualDeriv dy = weno5_deriv_y(phi_in, x, y, z);
                DualDeriv dz = weno5_deriv_z(phi_in, x, y, z);

                float px = (u >= 0.0f) ? dx.minus_d : dx.plus_d;
                float py = (v >= 0.0f) ? dy.minus_d : dy.plus_d;
                float pz = (w >= 0.0f) ? dz.minus_d : dz.plus_d;

                /* Mild capillary surface-tension curvature damping near interface */
                float lap = 0.0f;
                if (x > 0 && x < LS_NX - 1 && y > 0 && y < LS_NY - 1 && z > 0 && z < LS_NZ - 1) {
                    float c = phi_in[idx];
                    lap = (phi_in[ls_idx(x + 1, y, z)] + phi_in[ls_idx(x - 1, y, z)] +
                           phi_in[ls_idx(x, y + 1, z)] + phi_in[ls_idx(x, y - 1, z)] +
                           phi_in[ls_idx(x, y, z + 1)] + phi_in[ls_idx(x, y, z - 1)] - 6.0f * c) *
                          (LS_INV_DX * LS_INV_DX);
                }
                rhs_out[idx] = -(u * px + v * py + w * pz) + 0.0008f * lap;
            }
        }
    }
}

/* Vectorized relaxed-SIMD linear combination: dst = a * x + b * y + c * z */
static void vec_blend3_relaxed(float *dst, const float *x, const float *y, const float *z,
                               float a, float b, float c, int32_t n) {
    v128_t va = wasm_f32x4_splat(a);
    v128_t vb = wasm_f32x4_splat(b);
    v128_t vc = wasm_f32x4_splat(c);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        v128_t vz = wasm_v128_load(z + i);
        v128_t acc = wasm_f32x4_mul(va, vx);
        acc = wasm_f32x4_relaxed_madd(vb, vy, acc);
        acc = wasm_f32x4_relaxed_madd(vc, vz, acc);
        wasm_v128_store(dst + i, acc);
    }
    for (; i < n; i++) {
        dst[i] = a * x[i] + b * y[i] + c * z[i];
    }
}

void ls_update_velocity(LevelSetGrid *g, float t) {
    float phase = cosf(3.14159265f * t * 0.5f);
    for (int32_t z = 0; z < LS_NZ; z++) {
        float fz = (z + 0.5f) * LS_DX;
        float cz = cosf(3.14159265f * fz);
        float sz = sinf(3.14159265f * fz);
        float s2z = sinf(6.2831853f * fz);
        for (int32_t y = 0; y < LS_NY; y++) {
            float fy = (y + 0.5f) * LS_DX;
            float sy = sinf(3.14159265f * fy);
            float s2y = sinf(6.2831853f * fy);
            for (int32_t x = 0; x < LS_NX; x++) {
                float fx = (x + 0.5f) * LS_DX;
                float sx = sinf(3.14159265f * fx);
                float s2x = sinf(6.2831853f * fx);
                int32_t idx = ls_idx(x, y, z);

                /* Enright-style 3D swirling deformation + colliding droplet jet */
                float u_swirl = 2.0f * sx * sx * s2y * s2z * phase;
                float v_swirl = -s2x * sy * sy * s2z * phase;
                float w_swirl = -s2x * s2y * sz * sz * phase;
                float u_merge = -1.6f * (fx - 0.5f) * expf(-8.0f * ((fy - 0.5f) * (fy - 0.5f) + (fz - 0.5f) * (fz - 0.5f)));

                g->vx[idx] = u_swirl + u_merge;
                g->vy[idx] = v_swirl;
                g->vz[idx] = w_swirl + 0.35f * cz * sx;
            }
        }
    }
}

float ls_advect_rk3(LevelSetGrid *g, float dt) {
    /* Stage 1: phi1 = phi + dt * L(phi) */
    compute_hj_rhs(g, g->phi, g->rhs);
    vec_blend3_relaxed(g->phi1, g->phi, g->rhs, g->phi, 1.0f, dt, 0.0f, LS_TOTAL);

    /* Stage 2: phi2 = 0.75 * phi + 0.25 * phi1 + 0.25 * dt * L(phi1) */
    compute_hj_rhs(g, g->phi1, g->rhs);
    vec_blend3_relaxed(g->phi2, g->phi, g->phi1, g->rhs, 0.75f, 0.25f, 0.25f * dt, LS_TOTAL);

    /* Stage 3: phi = (1/3) * phi + (2/3) * phi2 + (2/3) * dt * L(phi2) */
    compute_hj_rhs(g, g->phi2, g->rhs);
    vec_blend3_relaxed(g->phi, g->phi, g->phi2, g->rhs, 1.0f / 3.0f, 2.0f / 3.0f, (2.0f / 3.0f) * dt, LS_TOTAL);

    /* Detect topological neck pinching / merging saddle points */
    uint32_t saddles = 0;
    for (int32_t z = 2; z < LS_NZ - 2; z++) {
        for (int32_t y = 2; y < LS_NY - 2; y++) {
            for (int32_t x = 2; x < LS_NX - 2; x++) {
                int32_t idx = ls_idx(x, y, z);
                float c = g->phi[idx];
                if (fabsf(c) < 1.2f * LS_DX) {
                    int sign_flips = 0;
                    if (g->phi[ls_idx(x - 1, y, z)] * g->phi[ls_idx(x + 1, y, z)] < 0.0f) sign_flips++;
                    if (g->phi[ls_idx(x, y - 1, z)] * g->phi[ls_idx(x, y + 1, z)] < 0.0f) sign_flips++;
                    if (g->phi[ls_idx(x, y, z - 1)] * g->phi[ls_idx(x, y, z + 1)] < 0.0f) sign_flips++;
                    if (sign_flips >= 2) saddles++;
                }
            }
        }
    }
    g->pinch_events += saddles;
    return ls_compute_volume(g);
}
