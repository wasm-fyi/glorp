#include "coastal.h"
#include <math.h>
#include <wasm_simd128.h>

/*
 * Solve linear wave dispersion omega^2 = g * k * tanh(k * h) via Newton-Raphson.
 * Returns phase velocity C = omega / k and group velocity C_g.
 */
static inline void solve_dispersion(float omega, float h, float *out_c, float *out_cg) {
    const float g = 9.81f;
    if (h <= 0.08f) {
        float c = sqrtf(g * 0.08f);
        *out_c = c;
        *out_cg = c;
        return;
    }
    /* Eckart shallow/deep initial guess */
    float k0 = (omega * omega) / g;
    float kh = k0 * h;
    float k = k0 / sqrtf(kh < 1.0f ? kh : 1.0f);
    if (k < 0.01f) k = 0.01f;

    for (int it = 0; it < 4; ++it) {
        float x = k * h;
        if (x > 12.0f) x = 12.0f;
        float e2x = expf(-2.0f * x);
        float th = (1.0f - e2x) / (1.0f + e2x);
        float sech2 = 1.0f - th * th;
        float f = g * k * th - omega * omega;
        float fp = g * (th + x * sech2);
        if (fabsf(fp) > 1e-6f) {
            k -= f / fp;
            if (k < 0.005f) k = 0.005f;
        }
    }
    float c = omega / k;
    float two_kh = 2.0f * k * h;
    float n_grp = (two_kh > 18.0f) ? 0.5f : 0.5f * (1.0f + two_kh / (0.5f * (expf(two_kh) - expf(-two_kh))));
    *out_c = c;
    *out_cg = c * n_grp;
}

/*
 * March deep-water oblique wave train shoreward (y = NY-1 down to y = 0)
 * using Snell's law refraction, shoaling conservation, and depth-limited breaking.
 */
void coastal_propagate_waves(CoastalModel *m, float h0, float period_s, float theta0) {
    const float g = 9.81f;
    const float rho = 1025.0f;
    const float omega = (2.0f * (float)M_PI) / period_s;
    const float gamma_b = 0.78f;

    float c_deep = 0.0f, cg_deep = 0.0f;
    solve_dispersion(omega, 25.0f, &c_deep, &cg_deep);
    float snell_const = sinf(theta0) / c_deep;

    /* Initialize offshore boundary row y = NY - 1 */
    for (int x = 0; x < COAST_NX; ++x) {
        int idx = (COAST_NY - 1) * COAST_NX + x;
        m->wave_h[idx] = h0;
        m->wave_ang[idx] = theta0;
        m->wave_diss[idx] = 0.0f;
    }

    /* Shoreward ray marching with lateral diffraction smoothing */
    for (int y = COAST_NY - 2; y >= 0; --y) {
        int row = y * COAST_NX;
        int prev_row = (y + 1) * COAST_NX;

        for (int x = 0; x < COAST_NX; ++x) {
            float z = m->elev[row + x];
            float depth = -z;
            if (depth <= 0.05f) {
                /* Dry land/cliff: remaining wave energy dissipates at shoreline toe */
                m->wave_h[row + x] = 0.0f;
                m->wave_ang[row + x] = m->wave_ang[prev_row + x];
                float h_inc = m->wave_h[prev_row + x];
                m->wave_diss[row + x] = 0.125f * rho * g * h_inc * h_inc;
                continue;
            }

            float c_loc = 0.0f, cg_loc = 0.0f;
            solve_dispersion(omega, depth, &c_loc, &cg_loc);

            /* Snell's law: sin(theta) = snell_const * c_loc, clamped to [-0.96, 0.96] */
            float st = snell_const * c_loc;
            if (st > 0.96f) st = 0.96f;
            if (st < -0.96f) st = -0.96f;
            float theta_loc = (float)atan((double)st / sqrt((double)(1.0f - st * st + 1e-6f)));

            /* Upwind wave energy fetch from (x - sign(theta), y + 1) */
            int x_up = x + (theta_loc >= 0.0f ? -1 : 1);
            if (x_up < 0) x_up = 0;
            if (x_up >= COAST_NX) x_up = COAST_NX - 1;
            int xm = (x > 0) ? x - 1 : 0;
            int xp = (x + 1 < COAST_NX) ? x + 1 : COAST_NX - 1;

            float h_prev = 0.65f * m->wave_h[prev_row + x]
                         + 0.25f * m->wave_h[prev_row + x_up]
                         + 0.05f * m->wave_h[prev_row + xm]
                         + 0.05f * m->wave_h[prev_row + xp];

            float z_prev = m->elev[prev_row + x];
            float d_prev = (-z_prev > 0.08f) ? -z_prev : 0.08f;
            float c_prev = 0.0f, cg_prev = 0.0f;
            solve_dispersion(omega, d_prev, &c_prev, &cg_prev);

            /* Shoaling factor sqrt(cg_prev * cos(theta_prev) / (cg_loc * cos(theta_loc))) */
            float cos_p = cosf(m->wave_ang[prev_row + x]);
            float cos_l = cosf(theta_loc);
            float shoal = sqrtf((cg_prev * cos_p + 1e-4f) / (cg_loc * cos_l + 1e-4f));
            if (shoal > 1.35f) shoal = 1.35f;

            float h_shoaled = h_prev * shoal;
            float h_break = gamma_b * depth;
            float h_final = (h_shoaled > h_break) ? h_break : h_shoaled;
            float diss = 0.125f * rho * g * (h_shoaled * h_shoaled - h_final * h_final);
            if (diss < 0.0f) diss = 0.0f;

            m->wave_h[row + x] = h_final;
            m->wave_ang[row + x] = 0.7f * theta_loc + 0.3f * m->wave_ang[prev_row + x];
            m->wave_diss[row + x] = diss;
        }
    }

    /* Vectorized horizontal smoothing of wave dissipation across surf zone */
    const v128_t w_ctr = wasm_f32x4_splat(0.6f);
    const v128_t w_nb  = wasm_f32x4_splat(0.2f);
    for (int y = 1; y < COAST_NY - 1; ++y) {
        float *drow = &m->wave_diss[y * COAST_NX];
        float *srow = &m->scratch[y * COAST_NX];
        srow[0] = drow[0];
        srow[COAST_NX - 1] = drow[COAST_NX - 1];
        for (int x = 4; x <= COAST_NX - 8; x += 4) {
            v128_t vc = wasm_v128_load(&drow[x]);
            v128_t vl = wasm_v128_load(&drow[x - 1]);
            v128_t vr = wasm_v128_load(&drow[x + 1]);
            v128_t sm = wasm_f32x4_relaxed_madd(vc, w_ctr, wasm_f32x4_mul(wasm_f32x4_add(vl, vr), w_nb));
            wasm_v128_store(&srow[x], sm);
        }
        for (int x = 4; x <= COAST_NX - 8; ++x) {
            drow[x] = srow[x];
        }
    }
}
