#include "tunnel.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline int cidx(int i, int j, int k) { return (k * NY + j) * NX + i; }
static inline int uidx(int i, int j, int k) { return (k * NY + j) * (NX + 1) + i; }
static inline int vidx(int i, int j, int k) { return (k * (NY + 1) + j) * NX + i; }
static inline int widx(int i, int j, int k) { return (k * NY + j) * NX + i; }

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static float sample_trilinear_u(const float *u, float x, float y, float z) {
    x = clampf(x, 0.0f, (float)NX - 0.001f);
    y = clampf(y - 0.5f, 0.0f, (float)(NY - 1) - 0.001f);
    z = clampf(z - 0.5f, 0.0f, (float)(NZ - 1) - 0.001f);
    int i0 = (int)x, j0 = (int)y, k0 = (int)z;
    float fx = x - (float)i0, fy = y - (float)j0, fz = z - (float)k0;

    v128_t c0 = wasm_f32x4_make(
        u[uidx(i0, j0, k0)], u[uidx(i0, j0 + 1, k0)],
        u[uidx(i0, j0, k0 + 1)], u[uidx(i0, j0 + 1, k0 + 1)]);
    v128_t c1 = wasm_f32x4_make(
        u[uidx(i0 + 1, j0, k0)], u[uidx(i0 + 1, j0 + 1, k0)],
        u[uidx(i0 + 1, j0, k0 + 1)], u[uidx(i0 + 1, j0 + 1, k0 + 1)]);
    v128_t vfx = wasm_f32x4_splat(fx);
    v128_t lx = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c1, c0), vfx, c0);
    float b0 = wasm_f32x4_extract_lane(lx, 0) + fy * (wasm_f32x4_extract_lane(lx, 1) - wasm_f32x4_extract_lane(lx, 0));
    float b1 = wasm_f32x4_extract_lane(lx, 2) + fy * (wasm_f32x4_extract_lane(lx, 3) - wasm_f32x4_extract_lane(lx, 2));
    return b0 + fz * (b1 - b0);
}

static float sample_trilinear_v(const float *v, float x, float y, float z) {
    x = clampf(x - 0.5f, 0.0f, (float)(NX - 1) - 0.001f);
    y = clampf(y, 0.0f, (float)NY - 0.001f);
    z = clampf(z - 0.5f, 0.0f, (float)(NZ - 1) - 0.001f);
    int i0 = (int)x, j0 = (int)y, k0 = (int)z;
    float fx = x - (float)i0, fy = y - (float)j0, fz = z - (float)k0;

    v128_t c0 = wasm_f32x4_make(
        v[vidx(i0, j0, k0)], v[vidx(i0, j0 + 1, k0)],
        v[vidx(i0, j0, k0 + 1)], v[vidx(i0, j0 + 1, k0 + 1)]);
    v128_t c1 = wasm_f32x4_make(
        v[vidx(i0 + 1, j0, k0)], v[vidx(i0 + 1, j0 + 1, k0)],
        v[vidx(i0 + 1, j0, k0 + 1)], v[vidx(i0 + 1, j0 + 1, k0 + 1)]);
    v128_t vfx = wasm_f32x4_splat(fx);
    v128_t lx = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c1, c0), vfx, c0);
    float b0 = wasm_f32x4_extract_lane(lx, 0) + fy * (wasm_f32x4_extract_lane(lx, 1) - wasm_f32x4_extract_lane(lx, 0));
    float b1 = wasm_f32x4_extract_lane(lx, 2) + fy * (wasm_f32x4_extract_lane(lx, 3) - wasm_f32x4_extract_lane(lx, 2));
    return b0 + fz * (b1 - b0);
}

static float sample_trilinear_w(const float *w, float x, float y, float z) {
    x = clampf(x - 0.5f, 0.0f, (float)(NX - 1) - 0.001f);
    y = clampf(y - 0.5f, 0.0f, (float)(NY - 1) - 0.001f);
    z = clampf(z, 0.0f, (float)NZ - 0.001f);
    int i0 = (int)x, j0 = (int)y, k0 = (int)z;
    float fx = x - (float)i0, fy = y - (float)j0, fz = z - (float)k0;

    v128_t c0 = wasm_f32x4_make(
        w[widx(i0, j0, k0)], w[widx(i0, j0 + 1, k0)],
        w[widx(i0, j0, k0 + 1)], w[widx(i0, j0 + 1, k0 + 1)]);
    v128_t c1 = wasm_f32x4_make(
        w[widx(i0 + 1, j0, k0)], w[widx(i0 + 1, j0 + 1, k0)],
        w[widx(i0 + 1, j0, k0 + 1)], w[widx(i0 + 1, j0 + 1, k0 + 1)]);
    v128_t vfx = wasm_f32x4_splat(fx);
    v128_t lx = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c1, c0), vfx, c0);
    float b0 = wasm_f32x4_extract_lane(lx, 0) + fy * (wasm_f32x4_extract_lane(lx, 1) - wasm_f32x4_extract_lane(lx, 0));
    float b1 = wasm_f32x4_extract_lane(lx, 2) + fy * (wasm_f32x4_extract_lane(lx, 3) - wasm_f32x4_extract_lane(lx, 2));
    return b0 + fz * (b1 - b0);
}

static void apply_inflow_and_drag_bc(TunnelGrid *g, float t) {
    for (int k = 0; k < NZ; k++) {
        for (int j = 0; j < NY; j++) {
            float y_norm = ((float)j + 0.5f) / (float)NY;
            // Thin turbulent boundary layer near tunnel floor
            float bl = (y_norm < 0.14f) ? (y_norm / 0.14f) : 1.0f;
            float turb = 0.04f * stb_perlin_noise3(0.3f * t, 0.25f * (float)j, 0.25f * (float)k, 0, 0, 0);
            float u_in = (1.0f + turb) * bl;
            if (j == 0) u_in = 0.0f;
            g->u[uidx(0, j, k)] = u_in;
            // Zero-gradient convective outflow at i = NX
            g->u[uidx(NX, j, k)] = g->u[uidx(NX - 1, j, k)];
        }
    }
    // Enforce cut-cell no-penetration damping on face velocities
    for (int i = 0; i < NU; i++) g->u[i] *= g->ax[i];
    for (int i = 0; i < NV; i++) g->v[i] *= g->ay[i];
    for (int i = 0; i < NW; i++) g->w[i] *= g->az[i];
}

static void advect_velocities(TunnelGrid *g, float dt, float h) {
    const float inv_h = 1.0f / h;
    for (int k = 1; k < NZ - 1; k++) {
        for (int j = 1; j < NY - 1; j++) {
            for (int i = 1; i < NX; i++) {
                int id = uidx(i, j, k);
                if (g->ax[id] <= 0.001f) { g->u_tmp[id] = 0.0f; continue; }
                float px = (float)i;
                float py = (float)j + 0.5f;
                float pz = (float)k + 0.5f;
                float vx = g->u[id];
                float vy = sample_trilinear_v(g->v, px, py, pz);
                float vz = sample_trilinear_w(g->w, px, py, pz);
                g->u_tmp[id] = sample_trilinear_u(g->u, px - dt * inv_h * vx, py - dt * inv_h * vy, pz - dt * inv_h * vz) * g->ax[id];
            }
        }
    }
    for (int k = 1; k < NZ - 1; k++) {
        for (int j = 1; j < NY; j++) {
            for (int i = 1; i < NX - 1; i++) {
                int id = vidx(i, j, k);
                if (g->ay[id] <= 0.001f) { g->v_tmp[id] = 0.0f; continue; }
                float px = (float)i + 0.5f;
                float py = (float)j;
                float pz = (float)k + 0.5f;
                float vx = sample_trilinear_u(g->u, px, py, pz);
                float vy = g->v[id];
                float vz = sample_trilinear_w(g->w, px, py, pz);
                g->v_tmp[id] = sample_trilinear_v(g->v, px - dt * inv_h * vx, py - dt * inv_h * vy, pz - dt * inv_h * vz) * g->ay[id];
            }
        }
    }
    for (int k = 1; k < NZ; k++) {
        for (int j = 1; j < NY - 1; j++) {
            for (int i = 1; i < NX - 1; i++) {
                int id = widx(i, j, k);
                if (g->az[id] <= 0.001f) { g->w_tmp[id] = 0.0f; continue; }
                float px = (float)i + 0.5f;
                float py = (float)j + 0.5f;
                float pz = (float)k;
                float vx = sample_trilinear_u(g->u, px, py, pz);
                float vy = sample_trilinear_v(g->v, px, py, pz);
                float vz = g->w[id];
                g->w_tmp[id] = sample_trilinear_w(g->w, px - dt * inv_h * vx, py - dt * inv_h * vy, pz - dt * inv_h * vz) * g->az[id];
            }
        }
    }
    memcpy(g->u, g->u_tmp, sizeof(g->u));
    memcpy(g->v, g->v_tmp, sizeof(g->v));
    memcpy(g->w, g->w_tmp, sizeof(g->w));
}

/* Tail-call mutually recursive Red-Black Gauss-Seidel cut-cell pressure solver */
static void rbgs_black_sweep(TunnelGrid *g, int sweep_rem, float omega);

__attribute__((noinline))
static void rbgs_color_sweep(TunnelGrid *g, int color, float omega) {
    for (int k = 1; k < NZ - 1; k++) {
        for (int j = 1; j < NY - 1; j++) {
            int start_i = 1 + (((j + k + color) & 1));
            for (int i = start_i; i < NX - 1; i += 2) {
                int id = cidx(i, j, k);
                if (g->vol_frac[id] <= 0.01f) {
                    g->p[id] = 0.0f;
                    continue;
                }
                float ax0 = g->ax[uidx(i, j, k)];
                float ax1 = g->ax[uidx(i + 1, j, k)];
                float ay0 = g->ay[vidx(i, j, k)];
                float ay1 = g->ay[vidx(i, j + 1, k)];
                float az0 = g->az[widx(i, j, k)];
                float az1 = g->az[widx(i, j, k + 1)];
                float diag = ax0 + ax1 + ay0 + ay1 + az0 + az1;
                if (diag <= 1.0e-5f) {
                    g->p[id] = 0.0f;
                    continue;
                }

                // Relaxed-SIMD 4-lane neighbor dot product
                v128_t va = wasm_f32x4_make(ax0, ax1, ay0, ay1);
                v128_t vp = wasm_f32x4_make(
                    g->p[cidx(i - 1, j, k)], g->p[cidx(i + 1, j, k)],
                    g->p[cidx(i, j - 1, k)], g->p[cidx(i, j + 1, k)]);
                v128_t acc = wasm_f32x4_relaxed_madd(va, vp, wasm_f32x4_splat(0.0f));
                float sum_xy = wasm_f32x4_extract_lane(acc, 0)
                             + wasm_f32x4_extract_lane(acc, 1)
                             + wasm_f32x4_extract_lane(acc, 2)
                             + wasm_f32x4_extract_lane(acc, 3);
                float sum_z = az0 * g->p[cidx(i, j, k - 1)] + az1 * g->p[cidx(i, j, k + 1)];
                float p_gs = (sum_xy + sum_z - g->div[id]) / diag;
                g->p[id] = (1.0f - omega) * g->p[id] + omega * p_gs;
            }
        }
    }

    // Outlet Dirichlet gauge p = 0 at i = NX - 1
    for (int k = 0; k < NZ; k++) {
        for (int j = 0; j < NY; j++) {
            g->p[cidx(NX - 1, j, k)] = 0.0f;
            g->p[cidx(0, j, k)] = g->p[cidx(1, j, k)];
        }
    }
}

__attribute__((noinline))
static void rbgs_red_sweep(TunnelGrid *g, int sweep_rem, float omega) {
    if (sweep_rem <= 0) return;
    rbgs_color_sweep(g, 0, omega);
    __attribute__((musttail)) return rbgs_black_sweep(g, sweep_rem, omega);
}

__attribute__((noinline))
static void rbgs_black_sweep(TunnelGrid *g, int sweep_rem, float omega) {
    rbgs_color_sweep(g, 1, omega);
    if (sweep_rem <= 1) return;
    __attribute__((musttail)) return rbgs_red_sweep(g, sweep_rem - 1, omega);
}

static void rbgs_pressure_sweep_tail(TunnelGrid *g, int sweep_rem, int color, float omega) {
    (void)color;
    rbgs_red_sweep(g, sweep_rem, omega);
}

void run_wind_tunnel(TunnelGrid *g, int steps, AeroResult *res) {
    const float h = 4.0f / (float)NX;
    const float dt = 0.035f;

    // Initialize uniform freestream
    for (int i = 0; i < NU; i++) g->u[i] = g->ax[i];

    for (int s = 0; s < steps; s++) {
        float t = (float)s * dt;
        apply_inflow_and_drag_bc(g, t);
        advect_velocities(g, dt, h);
        apply_inflow_and_drag_bc(g, t);

        // Compute cut-cell divergence rhs (scaled by h^2 / dt for pressure Laplacian)
        for (int k = 1; k < NZ - 1; k++) {
            for (int j = 1; j < NY - 1; j++) {
                for (int i = 1; i < NX - 1; i++) {
                    int id = cidx(i, j, k);
                    if (g->vol_frac[id] <= 0.01f) {
                        g->div[id] = 0.0f;
                        continue;
                    }
                    float fx0 = g->ax[uidx(i, j, k)] * g->u[uidx(i, j, k)];
                    float fx1 = g->ax[uidx(i + 1, j, k)] * g->u[uidx(i + 1, j, k)];
                    float fy0 = g->ay[vidx(i, j, k)] * g->v[vidx(i, j, k)];
                    float fy1 = g->ay[vidx(i, j + 1, k)] * g->v[vidx(i, j + 1, k)];
                    float fz0 = g->az[widx(i, j, k)] * g->w[widx(i, j, k)];
                    float fz1 = g->az[widx(i, j, k + 1)] * g->w[widx(i, j, k + 1)];
                    g->div[id] = ((fx1 - fx0) + (fy1 - fy0) + (fz1 - fz0)) * (h / dt);
                }
            }
        }

        rbgs_pressure_sweep_tail(g, 14, 0, 1.45f);

        // Pressure projection
        const float dt_inv_h = dt / h;
        for (int k = 1; k < NZ - 1; k++) {
            for (int j = 1; j < NY - 1; j++) {
                for (int i = 1; i < NX; i++) {
                    int id = uidx(i, j, k);
                    if (g->ax[id] > 0.01f) {
                        g->u[id] -= dt_inv_h * (g->p[cidx(i, j, k)] - g->p[cidx(i - 1, j, k)]);
                    }
                }
            }
        }
        for (int k = 1; k < NZ - 1; k++) {
            for (int j = 1; j < NY; j++) {
                for (int i = 1; i < NX - 1; i++) {
                    int id = vidx(i, j, k);
                    if (g->ay[id] > 0.01f) {
                        g->v[id] -= dt_inv_h * (g->p[cidx(i, j, k)] - g->p[cidx(i, j - 1, k)]);
                    }
                }
            }
        }
        for (int k = 1; k < NZ; k++) {
            for (int j = 1; j < NY - 1; j++) {
                for (int i = 1; i < NX - 1; i++) {
                    int id = widx(i, j, k);
                    if (g->az[id] > 0.01f) {
                        g->w[id] -= dt_inv_h * (g->p[cidx(i, j, k)] - g->p[cidx(i, j, k - 1)]);
                    }
                }
            }
        }
    }

    // Integrate aerodynamic drag and lift forces on cut-cell vehicle surface
    double fx_sum = 0.0, fy_sum = 0.0, p_max = -1.0e9, p_min = 1.0e9;
    double area_frontal = 0.28; // approximate vehicle frontal projection area
    for (int id = 0; id < NCELLS; id++) {
        float sa = g->surf_area[id];
        if (sa > 0.0f) {
            float pval = g->p[id];
            if (pval > p_max) p_max = pval;
            if (pval < p_min) p_min = pval;
            fx_sum += (double)pval * (double)g->surf_nx[id] * (double)sa;
            fy_sum += (double)pval * (double)g->surf_ny[id] * (double)sa;
        }
    }

    // Wake turbulent kinetic energy proxy downstream of vehicle (x in [2.3, 3.6])
    double wake_e = 0.0;
    int wake_cnt = 0;
    for (int k = 4; k < NZ - 4; k++) {
        for (int j = 2; j < NY - 4; j++) {
            for (int i = 28; i < NX - 4; i++) {
                float u = g->u[uidx(i, j, k)] - 1.0f;
                float v = g->v[vidx(i, j, k)];
                float w = g->w[widx(i, j, k)];
                wake_e += (double)(u * u + v * v + w * w);
                wake_cnt++;
            }
        }
    }

    res->cd = fx_sum / (0.5 * area_frontal);
    res->cl = fy_sum / (0.5 * area_frontal);
    res->front_p_max = p_max;
    res->rear_p_min = p_min;
    res->wake_tke = (wake_cnt > 0) ? (wake_e / (double)wake_cnt) : 0.0;
}
