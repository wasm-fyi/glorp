#include "mac_grid.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static inline float clampf_ibm(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static void apply_velocity_bcs(MacGrid *g, uint32_t step_idx) {
    float u_in = g->u_in;
    /* Brief asymmetric inlet trip during startup (first 16 steps) to trigger Karman street quickly */
    float trip = (step_idx < 16) ? (0.14f * sinf((float)step_idx * 0.3927f)) : 0.0f;
    float H = (float)NY * g->dx;

    for (int j = 0; j < NY; j++) {
        float yc = ((float)j + 0.5f) * g->dx;
        /* Smooth inflow profile near walls + uniform core */
        float wall_blend = sinf(3.14159265f * clampf_ibm(yc / (0.15f * H), 0.0f, 0.5f)) *
                           sinf(3.14159265f * clampf_ibm((H - yc) / (0.15f * H), 0.0f, 0.5f));
        g->u[j * U_STRIDE + 0] = u_in * (0.25f + 0.75f * wall_blend);
        /* Zero-gradient convective outflow at x = NX */
        g->u[j * U_STRIDE + NX] = g->u[j * U_STRIDE + (NX - 1)];
    }

    for (int j = 0; j <= NY; j++) {
        g->v[j * NX + 0] = trip * sinf(3.14159265f * (float)j / (float)NY);
        g->v[j * NX + (NX - 1)] = g->v[j * NX + (NX - 2)];
    }

    /* Free-slip top & bottom channel walls */
    for (int i = 0; i < NX; i++) {
        g->v[0 * NX + i] = 0.0f;
        g->v[NY * NX + i] = 0.0f;
    }
    for (int i = 0; i <= NX; i++) {
        g->u[0 * U_STRIDE + i] = g->u[1 * U_STRIDE + i];
        g->u[(NY - 1) * U_STRIDE + i] = g->u[(NY - 2) * U_STRIDE + i];
    }
}

static void predict_momentum_and_ibm(MacGrid *g, uint32_t step_idx, float *out_drag, float *out_lift) {
    float dt = g->dt;
    float inv_dx = g->inv_dx;
    float inv_dx2 = inv_dx * inv_dx;
    float nu = g->nu;
    float drag_sum = 0.0f;
    float lift_sum = 0.0f;

    /* 1. Predict u* at interior vertical faces */
    for (int j = 1; j < NY - 1; j++) {
        int row = j * U_STRIDE;
        int row_m = (j - 1) * U_STRIDE;
        int row_p = (j + 1) * U_STRIDE;

        for (int i = 1; i < NX; i++) {
            float u0 = g->u[row + i];
            float uL = g->u[row + i - 1];
            float uR = g->u[row + i + 1];
            float uB = g->u[row_m + i];
            float uT = g->u[row_p + i];

            /* Interpolate v to vertical u-face (i, j) */
            float v_avg = 0.25f * (
                g->v[j * NX + (i - 1)] + g->v[j * NX + i] +
                g->v[(j + 1) * NX + (i - 1)] + g->v[(j + 1) * NX + i]
            );

            /* 1st/2nd order hybrid upwind convection for unconditional stability at Re~120 */
            float dudx = (u0 >= 0.0f) ? (u0 - uL) * inv_dx : (uR - u0) * inv_dx;
            float dudy = (v_avg >= 0.0f) ? (u0 - uB) * inv_dx : (uT - u0) * inv_dx;
            float lap_u = (uL + uR + uB + uT - 4.0f * u0) * inv_dx2;

            float u_pred = u0 + dt * (-(u0 * dudx + v_avg * dudy) + nu * lap_u);

            /* Direct-forcing immersed boundary: f_ibm = mask * (0 - u_pred) / dt */
            float m = g->mask_u[row + i];
            float du_ibm = m * (-u_pred);
            drag_sum -= du_ibm / dt;
            g->u_star[row + i] = clampf_ibm(u_pred + du_ibm, -4.0f, 4.0f);
        }
    }

    /* Copy boundary columns/rows of u into u_star */
    for (int j = 0; j < NY; j++) {
        g->u_star[j * U_STRIDE + 0] = g->u[j * U_STRIDE + 0];
        g->u_star[j * U_STRIDE + NX] = g->u[j * U_STRIDE + (NX - 1)];
    }
    for (int i = 0; i <= NX; i++) {
        g->u_star[0 * U_STRIDE + i] = g->u_star[1 * U_STRIDE + i];
        g->u_star[(NY - 1) * U_STRIDE + i] = g->u_star[(NY - 2) * U_STRIDE + i];
    }

    /* 2. Predict v* at interior horizontal faces */
    for (int j = 1; j < NY; j++) {
        int row = j * NX;
        int row_m = (j - 1) * NX;
        int row_p = (j + 1) * NX;

        for (int i = 1; i < NX - 1; i++) {
            float v0 = g->v[row + i];
            float vL = g->v[row + i - 1];
            float vR = g->v[row + i + 1];
            float vB = g->v[row_m + i];
            float vT = g->v[row_p + i];

            float u_avg = 0.25f * (
                g->u[(j - 1) * U_STRIDE + i] + g->u[(j - 1) * U_STRIDE + i + 1] +
                g->u[j * U_STRIDE + i] + g->u[j * U_STRIDE + i + 1]
            );

            float dvdx = (u_avg >= 0.0f) ? (v0 - vL) * inv_dx : (vR - v0) * inv_dx;
            float dvdy = (v0 >= 0.0f) ? (v0 - vB) * inv_dx : (vT - v0) * inv_dx;
            float lap_v = (vL + vR + vB + vT - 4.0f * v0) * inv_dx2;

            float v_pred = v0 + dt * (-(u_avg * dvdx + v0 * dvdy) + nu * lap_v);

            float m = g->mask_v[row + i];
            float dv_ibm = m * (-v_pred);
            lift_sum -= dv_ibm / dt;
            g->v_star[row + i] = clampf_ibm(v_pred + dv_ibm, -4.0f, 4.0f);
        }
    }

    for (int i = 0; i < NX; i++) {
        g->v_star[0 * NX + i] = 0.0f;
        g->v_star[NY * NX + i] = 0.0f;
    }
    for (int j = 0; j <= NY; j++) {
        g->v_star[j * NX + 0] = g->v[j * NX + 0];
        g->v_star[j * NX + (NX - 1)] = g->v_star[j * NX + (NX - 2)];
    }

    float cell_area = g->dx * g->dx;
    *out_drag = drag_sum * cell_area;
    *out_lift = lift_sum * cell_area;
    (void)step_idx;
}

static void solve_pressure_poisson_simd(MacGrid *g) {
    float inv_dx_dt = g->inv_dx / g->dt;
    float dx2 = g->dx * g->dx;
    v128_t v_inv_dx_dt = wasm_f32x4_splat(inv_dx_dt);
    v128_t v_dx2 = wasm_f32x4_splat(dx2);
    v128_t v_qtr = wasm_f32x4_splat(0.25f);
    v128_t v_omega = wasm_f32x4_splat(1.35f);
    v128_t v_one_m_omega = wasm_f32x4_splat(1.0f - 1.35f);

    /* Compute RHS = div(u*) / dt using SIMD128 4-cell vectorization */
    for (int j = 0; j < NY; j++) {
        int u_row = j * U_STRIDE;
        int v_row = j * NX;
        int v_row_p = (j + 1) * NX;
        int c_row = j * NX;

        for (int i = 0; i < NX; i += 4) {
            v128_t uL = wasm_v128_load(&g->u_star[u_row + i]);
            v128_t uR = wasm_v128_load(&g->u_star[u_row + i + 1]);
            v128_t vB = wasm_v128_load(&g->v_star[v_row + i]);
            v128_t vT = wasm_v128_load(&g->v_star[v_row_p + i]);

            v128_t div = wasm_f32x4_add(wasm_f32x4_sub(uR, uL), wasm_f32x4_sub(vT, vB));
            v128_t rhs = wasm_f32x4_mul(div, v_inv_dx_dt);
            wasm_v128_store(&g->rhs[c_row + i], rhs);
        }
    }

    /* 28 vectorized Jacobi-SOR sweeps for Poisson pressure p */
    for (int it = 0; it < 28; it++) {
        /* Enforce Neumann BCs on top/bottom/inlet and p=0 at outlet before sweep */
        for (int j = 0; j < NY; j++) {
            g->p[j * NX + (NX - 1)] = 0.0f;
        }

        for (int j = 1; j < NY - 1; j++) {
            int row = j * NX;
            int row_m = (j - 1) * NX;
            int row_p = (j + 1) * NX;

            for (int i = 4; i < NX - 4; i += 4) {
                v128_t pC = wasm_v128_load(&g->p[row + i]);
                v128_t pL = wasm_v128_load(&g->p[row + i - 1]);
                v128_t pR = wasm_v128_load(&g->p[row + i + 1]);
                v128_t pB = wasm_v128_load(&g->p[row_m + i]);
                v128_t pT = wasm_v128_load(&g->p[row_p + i]);
                v128_t rhs = wasm_v128_load(&g->rhs[row + i]);

                v128_t sum_nbr = wasm_f32x4_add(wasm_f32x4_add(pL, pR), wasm_f32x4_add(pB, pT));
                v128_t gs = wasm_f32x4_mul(wasm_f32x4_sub(sum_nbr, wasm_f32x4_mul(rhs, v_dx2)), v_qtr);
                v128_t p_new = wasm_f32x4_add(wasm_f32x4_mul(v_one_m_omega, pC), wasm_f32x4_mul(v_omega, gs));
                wasm_v128_store(&g->p[row + i], p_new);
            }

            /* Scalar edges i = 1..3 and NX-4..NX-2 */
            for (int i = 1; i < 4; i++) {
                float gs = 0.25f * (g->p[row + i - 1] + g->p[row + i + 1] + g->p[row_m + i] + g->p[row_p + i] - dx2 * g->rhs[row + i]);
                g->p[row + i] = 0.65f * gs + 0.35f * g->p[row + i];
            }
            for (int i = NX - 4; i < NX - 1; i++) {
                float gs = 0.25f * (g->p[row + i - 1] + g->p[row + i + 1] + g->p[row_m + i] + g->p[row_p + i] - dx2 * g->rhs[row + i]);
                g->p[row + i] = 0.65f * gs + 0.35f * g->p[row + i];
            }
        }

        /* Neumann pressure boundaries */
        for (int i = 0; i < NX; i++) {
            g->p[0 * NX + i] = g->p[1 * NX + i];
            g->p[(NY - 1) * NX + i] = g->p[(NY - 2) * NX + i];
        }
        for (int j = 0; j < NY; j++) {
            g->p[j * NX + 0] = g->p[j * NX + 1];
        }
    }
}

static float project_velocity_and_measure_div(MacGrid *g) {
    float dt_inv_dx = g->dt * g->inv_dx;

    for (int j = 1; j < NY - 1; j++) {
        int u_row = j * U_STRIDE;
        int c_row = j * NX;
        for (int i = 1; i < NX; i++) {
            float dp = g->p[c_row + i] - g->p[c_row + i - 1];
            float u_proj = g->u_star[u_row + i] - dt_inv_dx * dp;
            g->u[u_row + i] = (1.0f - g->mask_u[u_row + i]) * u_proj;
        }
    }

    for (int j = 1; j < NY; j++) {
        int v_row = j * NX;
        int c_row_m = (j - 1) * NX;
        for (int i = 1; i < NX - 1; i++) {
            float dp = g->p[v_row + i] - g->p[c_row_m + i];
            float v_proj = g->v_star[v_row + i] - dt_inv_dx * dp;
            g->v[v_row + i] = (1.0f - g->mask_v[v_row + i]) * v_proj;
        }
    }

    float max_div = 0.0f;
    for (int j = 2; j < NY - 2; j++) {
        int u_row = j * U_STRIDE;
        int v_row = j * NX;
        for (int i = 2; i < NX - 2; i++) {
            float d = fabsf((g->u[u_row + i + 1] - g->u[u_row + i] + g->v[(j + 1) * NX + i] - g->v[v_row + i]) * g->inv_dx);
            if (d > max_div) max_div = d;
        }
    }
    return max_div;
}

void mac_compute_vorticity(MacGrid *g) {
    float inv_2dx = 0.5f * g->inv_dx;
    for (int j = 1; j < NY - 1; j++) {
        for (int i = 1; i < NX - 1; i++) {
            float dvdx = (g->v[j * NX + i + 1] - g->v[j * NX + i - 1]) * inv_2dx;
            float dudy = (g->u[(j + 1) * U_STRIDE + i] - g->u[(j - 1) * U_STRIDE + i]) * inv_2dx;
            g->vort[j * NX + i] = dvdx - dudy;
        }
    }
}

StepMetrics mac_step_ibm(MacGrid *g, uint32_t step_idx) {
    StepMetrics m = {0};
    apply_velocity_bcs(g, step_idx);
    predict_momentum_and_ibm(g, step_idx, &m.drag_force, &m.lift_force);
    solve_pressure_poisson_simd(g);
    m.max_div = project_velocity_and_measure_div(g);
    apply_velocity_bcs(g, step_idx);

    mac_compute_vorticity(g);
    float enstrophy = 0.0f;
    for (int j = 2; j < NY - 2; j++) {
        for (int i = 34; i < NX - 4; i++) {
            float w = g->vort[j * NX + i];
            enstrophy += w * w;
        }
    }
    m.wake_enstrophy = enstrophy * g->dx * g->dx;
    return m;
}

/// Uses SIMD128 saturating float-to-int (i32x4.trunc_sat_f32x4) to quantize fields and hashes via XXH64.
uint64_t mac_quantize_simd_digest(const MacGrid *g, int32_t *scratch, uint64_t seed) {
    v128_t v_scale = wasm_f32x4_splat(4096.0f);
    v128_t v_lo = wasm_f32x4_splat(-128.0f);
    v128_t v_hi = wasm_f32x4_splat(128.0f);

    for (int i = 0; i < CELL_COUNT; i += 4) {
        v128_t vp = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(&g->p[i]), v_lo), v_hi);
        v128_t vw = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(&g->vort[i]), v_lo), v_hi);
        v128_t qp = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vp, v_scale));
        v128_t qw = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vw, v_scale));
        wasm_v128_store(&scratch[i], qp);
        wasm_v128_store(&scratch[CELL_COUNT + i], qw);
    }

    return XXH64(scratch, (size_t)(CELL_COUNT * 2) * sizeof(int32_t), seed);
}
