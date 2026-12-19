#include "mrac.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

/*
 * Two-joint robotic manipulator with coupled second-order dynamics and unknown
 * payload / nonlinear friction uncertainty.
 *
 * Reference model per joint: ddx_m = -wn^2 * x_m - 2*zeta*wn * dx_m + wn^2 * r
 *   wn = 5.0 rad/s, zeta = 0.85 => A_m = [0, 1; -25, -8.5], B_m = [0; 25]
 * Lyapunov equation A_m^T P + P A_m = -I_2 yields:
 *   P = [1.552941, 0.020000; 0.020000, 0.061176]
 *   P * B = [0.020000 * 25; 0.061176 * 25] = [0.500000; 1.529412]
 */

static const float WN2 = 25.0f;
static const float TWO_ZETA_WN = 8.5f;
static const float PB0 = 0.500000f;
static const float PB1 = 1.529412f;

static void compute_regressor(const float x[4], float phi[4]) {
    phi[0] = sinf(x[0]);
    phi[1] = cosf(x[0] + x[2]);
    phi[2] = x[1] * fabsf(x[1]);
    phi[3] = x[3] * fabsf(x[3]);
}

static void proj_clamp(float *v, float limit) {
    if (*v > limit) *v = limit;
    if (*v < -limit) *v = -limit;
}

void mrac_init(MracState *s) {
    memset(s, 0, sizeof(*s));
    /* Initialize Kx/Kr at nominal inverse-model gains */
    s->kx[0] = -25.0f;
    s->kx[1] = -8.5f;
    s->kx[6] = -25.0f;
    s->kx[7] = -8.5f;
    s->kr[0] = 25.0f;
    s->kr[3] = 25.0f;
}

__attribute__((noinline))
MracStepMetrics mrac_step(MracState *s, float r1, float r2, float payload_kg, float dt) {
    v128_t vx = wasm_v128_load(s->x);
    v128_t vxm = wasm_v128_load(s->xm);
    v128_t ve = wasm_f32x4_sub(vx, vxm);

    float e[4];
    wasm_v128_store(e, ve);

    float phi[4];
    compute_regressor(s->x, phi);

    /* Control law u = Kx^T x + Kr^T r - Theta^T phi */
    v128_t vphi = wasm_v128_load(phi);
    v128_t vkx0 = wasm_v128_load(&s->kx[0]);
    v128_t vkx1 = wasm_v128_load(&s->kx[4]);
    v128_t vth0 = wasm_v128_load(&s->theta[0]);
    v128_t vth1 = wasm_v128_load(&s->theta[4]);

    v128_t px0 = wasm_f32x4_mul(vkx0, vx);
    v128_t px1 = wasm_f32x4_mul(vkx1, vx);
    v128_t pt0 = wasm_f32x4_mul(vth0, vphi);
    v128_t pt1 = wasm_f32x4_mul(vth1, vphi);

    float tx0[4], tx1[4], tt0[4], tt1[4];
    wasm_v128_store(tx0, px0);
    wasm_v128_store(tx1, px1);
    wasm_v128_store(tt0, pt0);
    wasm_v128_store(tt1, pt1);

    float u0 = (tx0[0] + tx0[1] + tx0[2] + tx0[3]) + s->kr[0] * r1 + s->kr[2] * r2 -
               (tt0[0] + tt0[1] + tt0[2] + tt0[3]);
    float u1 = (tx1[0] + tx1[1] + tx1[2] + tx1[3]) + s->kr[1] * r1 + s->kr[3] * r2 -
               (tt1[0] + tt1[1] + tt1[2] + tt1[3]);

    /* Actuator saturation */
    proj_clamp(&u0, 120.0f);
    proj_clamp(&u1, 120.0f);

    /* Plant dynamics with unknown payload inertia scaling Lambda and gravity/drag */
    float lambda0 = 1.0f / (1.0f + 0.32f * payload_kg);
    float lambda1 = 1.0f / (1.0f + 0.48f * payload_kg);

    float d_grav0 = (6.5f + 4.2f * payload_kg) * phi[0] + (1.8f + 1.4f * payload_kg) * phi[1] + 0.9f * phi[2];
    float d_grav1 = (2.1f + 1.9f * payload_kg) * phi[1] + 0.7f * phi[3] + 0.35f * s->x[1];

    float ddq1 = lambda0 * (u0 - d_grav0) - 2.2f * s->x[1] - 0.6f * s->x[2];
    float ddq2 = lambda1 * (u1 - d_grav1) - 1.9f * s->x[3] - 0.4f * s->x[0];

    /* Reference model dynamics */
    float ddm1 = -WN2 * s->xm[0] - TWO_ZETA_WN * s->xm[1] + WN2 * r1;
    float ddm2 = -WN2 * s->xm[2] - TWO_ZETA_WN * s->xm[3] + WN2 * r2;

    /* Semi-implicit Euler state integration in SIMD128 */
    float dx_dt[4] = { s->x[1], ddq1, s->x[3], ddq2 };
    float dxm_dt[4] = { s->xm[1], ddm1, s->xm[3], ddm2 };
    v128_t vdt = wasm_f32x4_splat(dt);

    vx = wasm_f32x4_add(vx, wasm_f32x4_mul(wasm_v128_load(dx_dt), vdt));
    vxm = wasm_f32x4_add(vxm, wasm_f32x4_mul(wasm_v128_load(dxm_dt), vdt));
    /* Keep velocities using updated derivatives for position stability */
    wasm_v128_store(s->x, vx);
    wasm_v128_store(s->xm, vxm);
    s->x[0] += 0.5f * ddq1 * dt * dt;
    s->x[2] += 0.5f * ddq2 * dt * dt;
    s->xm[0] += 0.5f * ddm1 * dt * dt;
    s->xm[2] += 0.5f * ddm2 * dt * dt;

    /* Lyapunov adaptive law with sigma-modification for robustness */
    float pe0 = PB0 * e[0] + PB1 * e[1];
    float pe1 = PB0 * e[2] + PB1 * e[3];

    const float gamma_x = 18.0f;
    const float gamma_r = 14.0f;
    const float gamma_th = 22.0f;
    const float sigma = 0.015f;

    v128_t vgx0 = wasm_f32x4_splat(-gamma_x * pe0 * dt);
    v128_t vgx1 = wasm_f32x4_splat(-gamma_x * pe1 * dt);
    v128_t vgt0 = wasm_f32x4_splat(gamma_th * pe0 * dt);
    v128_t vgt1 = wasm_f32x4_splat(gamma_th * pe1 * dt);
    v128_t vleak = wasm_f32x4_splat(1.0f - sigma * dt);

    vkx0 = wasm_f32x4_add(wasm_f32x4_mul(vkx0, vleak), wasm_f32x4_mul(vx, vgx0));
    vkx1 = wasm_f32x4_add(wasm_f32x4_mul(vkx1, vleak), wasm_f32x4_mul(vx, vgx1));
    vth0 = wasm_f32x4_add(wasm_f32x4_mul(vth0, vleak), wasm_f32x4_mul(vphi, vgt0));
    vth1 = wasm_f32x4_add(wasm_f32x4_mul(vth1, vleak), wasm_f32x4_mul(vphi, vgt1));

    wasm_v128_store(&s->kx[0], vkx0);
    wasm_v128_store(&s->kx[4], vkx1);
    wasm_v128_store(&s->theta[0], vth0);
    wasm_v128_store(&s->theta[4], vth1);

    s->kr[0] = s->kr[0] * (1.0f - sigma * dt) - gamma_r * r1 * pe0 * dt;
    s->kr[1] = s->kr[1] * (1.0f - sigma * dt) - gamma_r * r1 * pe1 * dt;
    s->kr[2] = s->kr[2] * (1.0f - sigma * dt) - gamma_r * r2 * pe0 * dt;
    s->kr[3] = s->kr[3] * (1.0f - sigma * dt) - gamma_r * r2 * pe1 * dt;

    for (int i = 0; i < 8; i++) {
        proj_clamp(&s->kx[i], 80.0f);
        proj_clamp(&s->theta[i], 60.0f);
    }
    for (int i = 0; i < 4; i++) {
        proj_clamp(&s->kr[i], 80.0f);
    }

    MracStepMetrics m;
    m.err_norm = sqrtf(e[0] * e[0] + e[1] * e[1] + e[2] * e[2] + e[3] * e[3]);
    m.u_norm = sqrtf(u0 * u0 + u1 * u1);
    return m;
}
