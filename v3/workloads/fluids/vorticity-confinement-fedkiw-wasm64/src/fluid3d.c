#include "fluid3d.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static inline int idx3(int x, int y, int z) {
    return (z * GRID_NY + y) * GRID_NX + x;
}

SmokeGrid3D *smoke_grid_create(void) {
    SmokeGrid3D *g = (SmokeGrid3D *)glorp_calloc(1, sizeof(SmokeGrid3D));
    g->u = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->v = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->w = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->u0 = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->v0 = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->w0 = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->dens = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->dens0 = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->temp = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->temp0 = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->p = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->div = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->wx = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->wy = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->wz = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->wmag = (float *)glorp_calloc(GRID_CELLS, sizeof(float));
    g->cell_kind = (int8_t *)glorp_calloc(GRID_CELLS, sizeof(int8_t));

    int cx = GRID_NX / 2;
    int cz = GRID_NZ / 2;
    for (int z = 0; z < GRID_NZ; z++) {
        for (int y = 0; y < GRID_NY; y++) {
            for (int x = 0; x < GRID_NX; x++) {
                int id = idx3(x, y, z);
                if (x == 0 || x == GRID_NX - 1 || y == 0 || y == GRID_NY - 1 || z == 0 || z == GRID_NZ - 1) {
                    g->cell_kind[id] = -1;
                } else if (y >= 2 && y <= 4) {
                    int dx = x - cx;
                    int dz = z - cz;
                    if (dx * dx + dz * dz <= 10) {
                        g->cell_kind[id] = 1;
                    }
                }
            }
        }
    }
    return g;
}

static void inject_plume_and_buoyancy(SmokeGrid3D *g, float dt, int step_idx) {
    float phase = 0.25f * (float)step_idx;
    float swirl_x = 0.45f * sinf(phase);
    float swirl_z = 0.45f * cosf(phase);

    /* Sign-extended int8_t cell_kind mask + thermal buoyancy */
    const v128_t v_buoy = wasm_f32x4_splat(1.85f * dt);
    const v128_t v_grav = wasm_f32x4_splat(-0.32f * dt);
    const v128_t v_decay = wasm_f32x4_splat(0.992f);

    for (int i = 0; i < GRID_CELLS; i += 4) {
        v128_t dens = wasm_v128_load(&g->dens[i]);
        v128_t temp = wasm_v128_load(&g->temp[i]);
        v128_t vy = wasm_v128_load(&g->v[i]);
        v128_t force = wasm_f32x4_add(wasm_f32x4_mul(temp, v_buoy), wasm_f32x4_mul(dens, v_grav));
        wasm_v128_store(&g->v[i], wasm_f32x4_add(vy, force));
        wasm_v128_store(&g->temp[i], wasm_f32x4_mul(temp, v_decay));
        wasm_v128_store(&g->dens[i], wasm_f32x4_mul(dens, v_decay));
    }

    for (int z = 1; z < GRID_NZ - 1; z++) {
        for (int y = 1; y < GRID_NY - 1; y++) {
            for (int x = 1; x < GRID_NX - 1; x++) {
                int id = idx3(x, y, z);
                int kind = (int)g->cell_kind[id]; /* exercises i32.extend8_s */
                if (kind == 1) {
                    g->dens[id] = 1.0f;
                    g->temp[id] = 1.4f;
                    float dx = (float)(x - GRID_NX / 2);
                    float dz = (float)(z - GRID_NZ / 2);
                    g->v[id] += 2.2f * dt;
                    g->u[id] += (swirl_x - 0.12f * dz) * dt;
                    g->w[id] += (swirl_z + 0.12f * dx) * dt;
                } else if (kind < 0) {
                    g->u[id] = 0.0f;
                    g->v[id] = 0.0f;
                    g->w[id] = 0.0f;
                }
            }
        }
    }
}

/* Steinhoff-Fedkiw vorticity confinement:
 * 1) Central-difference curl omega = nabla x u
 * 2) Normalized gradient N = grad(|omega|) / |grad(|omega|)|
 * 3) Confinement force f_conf = eps * h * (N x omega)
 */
static void apply_vorticity_confinement(SmokeGrid3D *g, float dt, float eps_vorticity, double *out_enstrophy) {
    const float h = 1.0f / (float)GRID_NX;
    const float half_inv_h = 0.5f * (float)GRID_NX;
    const int sx = 1;
    const int sy = GRID_NX;
    const int sz = GRID_NX * GRID_NY;

    double enstrophy = 0.0;

    for (int z = 1; z < GRID_NZ - 1; z++) {
        for (int y = 1; y < GRID_NY - 1; y++) {
            for (int x = 1; x < GRID_NX - 1; x++) {
                int id = idx3(x, y, z);
                float dw_dy = (g->w[id + sy] - g->w[id - sy]) * half_inv_h;
                float dv_dz = (g->v[id + sz] - g->v[id - sz]) * half_inv_h;
                float du_dz = (g->u[id + sz] - g->u[id - sz]) * half_inv_h;
                float dw_dx = (g->w[id + sx] - g->w[id - sx]) * half_inv_h;
                float dv_dx = (g->v[id + sx] - g->v[id - sx]) * half_inv_h;
                float du_dy = (g->u[id + sy] - g->u[id - sy]) * half_inv_h;

                float wx = dw_dy - dv_dz;
                float wy = du_dz - dw_dx;
                float wz = dv_dx - du_dy;

                g->wx[id] = wx;
                g->wy[id] = wy;
                g->wz[id] = wz;

                float w2 = wx * wx + wy * wy + wz * wz;
                g->wmag[id] = sqrtf(w2);
                enstrophy += 0.5 * (double)w2;
            }
        }
    }
    *out_enstrophy = enstrophy;

    const float scale = eps_vorticity * h * dt;
    for (int z = 2; z < GRID_NZ - 2; z++) {
        for (int y = 2; y < GRID_NY - 2; y++) {
            for (int x = 2; x < GRID_NX - 2; x++) {
                int id = idx3(x, y, z);
                if (g->cell_kind[id] < 0) continue;

                float gx = (g->wmag[id + sx] - g->wmag[id - sx]) * half_inv_h;
                float gy = (g->wmag[id + sy] - g->wmag[id - sy]) * half_inv_h;
                float gz = (g->wmag[id + sz] - g->wmag[id - sz]) * half_inv_h;

                float glen = sqrtf(gx * gx + gy * gy + gz * gz);
                if (glen > 1.0e-5f) {
                    float inv_g = 1.0f / glen;
                    float nx = gx * inv_g;
                    float ny = gy * inv_g;
                    float nz = gz * inv_g;

                    float wx = g->wx[id];
                    float wy = g->wy[id];
                    float wz = g->wz[id];

                    /* N x omega */
                    g->u[id] += scale * (ny * wz - nz * wy);
                    g->v[id] += scale * (nz * wx - nx * wz);
                    g->w[id] += scale * (nx * wy - ny * wx);
                }
            }
        }
    }
}

static inline float trilerp(const float *f, float x, float y, float z) {
    if (x < 0.5f) x = 0.5f;
    if (x > (float)GRID_NX - 1.5f) x = (float)GRID_NX - 1.5f;
    if (y < 0.5f) y = 0.5f;
    if (y > (float)GRID_NY - 1.5f) y = (float)GRID_NY - 1.5f;
    if (z < 0.5f) z = 0.5f;
    if (z > (float)GRID_NZ - 1.5f) z = (float)GRID_NZ - 1.5f;

    int x0 = (int)x;
    int y0 = (int)y;
    int z0 = (int)z;
    float tx = x - (float)x0;
    float ty = y - (float)y0;
    float tz = z - (float)z0;
    float sx = 1.0f - tx;
    float sy = 1.0f - ty;
    float sz = 1.0f - tz;

    int i000 = idx3(x0, y0, z0);
    int i100 = i000 + 1;
    int i010 = i000 + GRID_NX;
    int i110 = i010 + 1;
    int i001 = i000 + GRID_NX * GRID_NY;
    int i101 = i001 + 1;
    int i011 = i001 + GRID_NX;
    int i111 = i011 + 1;

    float c00 = sx * f[i000] + tx * f[i100];
    float c10 = sx * f[i010] + tx * f[i110];
    float c01 = sx * f[i001] + tx * f[i101];
    float c11 = sx * f[i011] + tx * f[i111];
    float c0 = sy * c00 + ty * c10;
    float c1 = sy * c01 + ty * c11;
    return sz * c0 + tz * c1;
}

static void advect_semi_lagrangian(SmokeGrid3D *g, float dt) {
    const float scale = dt * (float)GRID_NX;
    memcpy(g->u0, g->u, GRID_CELLS * sizeof(float));
    memcpy(g->v0, g->v, GRID_CELLS * sizeof(float));
    memcpy(g->w0, g->w, GRID_CELLS * sizeof(float));
    memcpy(g->dens0, g->dens, GRID_CELLS * sizeof(float));
    memcpy(g->temp0, g->temp, GRID_CELLS * sizeof(float));

    for (int z = 1; z < GRID_NZ - 1; z++) {
        for (int y = 1; y < GRID_NY - 1; y++) {
            for (int x = 1; x < GRID_NX - 1; x++) {
                int id = idx3(x, y, z);
                float bx = (float)x - scale * g->u0[id];
                float by = (float)y - scale * g->v0[id];
                float bz = (float)z - scale * g->w0[id];

                g->u[id] = trilerp(g->u0, bx, by, bz);
                g->v[id] = trilerp(g->v0, bx, by, bz);
                g->w[id] = trilerp(g->w0, bx, by, bz);
                g->dens[id] = trilerp(g->dens0, bx, by, bz);
                g->temp[id] = trilerp(g->temp0, bx, by, bz);
            }
        }
    }
}

static void project_incompressible(SmokeGrid3D *g) {
    const float h = 1.0f / (float)GRID_NX;
    const int sx = 1;
    const int sy = GRID_NX;
    const int sz = GRID_NX * GRID_NY;

    memset(g->p, 0, GRID_CELLS * sizeof(float));

    /* SIMD128 divergence computation over interior x-rows (x = 1..22, vectorized on 4-wide aligned chunks) */
    const v128_t v_half_h = wasm_f32x4_splat(-0.5f * h);
    for (int z = 1; z < GRID_NZ - 1; z++) {
        for (int y = 1; y < GRID_NY - 1; y++) {
            int row = idx3(0, y, z);
            int x = 1;
            for (; x + 3 < GRID_NX - 1; x += 4) {
                int id = row + x;
                v128_t du = wasm_f32x4_sub(wasm_v128_load(&g->u[id + sx]), wasm_v128_load(&g->u[id - sx]));
                v128_t dv = wasm_f32x4_sub(wasm_v128_load(&g->v[id + sy]), wasm_v128_load(&g->v[id - sy]));
                v128_t dw = wasm_f32x4_sub(wasm_v128_load(&g->w[id + sz]), wasm_v128_load(&g->w[id - sz]));
                v128_t sum = wasm_f32x4_add(du, wasm_f32x4_add(dv, dw));
                wasm_v128_store(&g->div[id], wasm_f32x4_mul(sum, v_half_h));
            }
            for (; x < GRID_NX - 1; x++) {
                int id = row + x;
                g->div[id] = -0.5f * h * (
                    (g->u[id + sx] - g->u[id - sx]) +
                    (g->v[id + sy] - g->v[id - sy]) +
                    (g->w[id + sz] - g->w[id - sz])
                );
            }
        }
    }

    /* 16 Gauss-Seidel pressure Poisson iterations */
    const float inv6 = 1.0f / 6.0f;
    for (int iter = 0; iter < 16; iter++) {
        for (int z = 1; z < GRID_NZ - 1; z++) {
            for (int y = 1; y < GRID_NY - 1; y++) {
                int row = idx3(0, y, z);
                for (int x = 1; x < GRID_NX - 1; x++) {
                    int id = row + x;
                    g->p[id] = (g->div[id] +
                        g->p[id - sx] + g->p[id + sx] +
                        g->p[id - sy] + g->p[id + sy] +
                        g->p[id - sz] + g->p[id + sz]) * inv6;
                }
            }
        }
    }

    /* SIMD128 velocity projection u -= grad(p) */
    const v128_t v_half_inv_h = wasm_f32x4_splat(0.5f * (float)GRID_NX);
    for (int z = 1; z < GRID_NZ - 1; z++) {
        for (int y = 1; y < GRID_NY - 1; y++) {
            int row = idx3(0, y, z);
            int x = 1;
            for (; x + 3 < GRID_NX - 1; x += 4) {
                int id = row + x;
                v128_t px = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(&g->p[id + sx]), wasm_v128_load(&g->p[id - sx])), v_half_inv_h);
                v128_t py = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(&g->p[id + sy]), wasm_v128_load(&g->p[id - sy])), v_half_inv_h);
                v128_t pz = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(&g->p[id + sz]), wasm_v128_load(&g->p[id - sz])), v_half_inv_h);

                wasm_v128_store(&g->u[id], wasm_f32x4_sub(wasm_v128_load(&g->u[id]), px));
                wasm_v128_store(&g->v[id], wasm_f32x4_sub(wasm_v128_load(&g->v[id]), py));
                wasm_v128_store(&g->w[id], wasm_f32x4_sub(wasm_v128_load(&g->w[id]), pz));
            }
            for (; x < GRID_NX - 1; x++) {
                int id = row + x;
                float half_inv_h = 0.5f * (float)GRID_NX;
                g->u[id] -= (g->p[id + sx] - g->p[id - sx]) * half_inv_h;
                g->v[id] -= (g->p[id + sy] - g->p[id - sy]) * half_inv_h;
                g->w[id] -= (g->p[id + sz] - g->p[id - sz]) * half_inv_h;
            }
        }
    }
}

void smoke_step(SmokeGrid3D *g, float dt, float eps_vorticity, int step_idx,
                double *out_enstrophy, double *out_kinetic) {
    inject_plume_and_buoyancy(g, dt, step_idx);
    apply_vorticity_confinement(g, dt, eps_vorticity, out_enstrophy);
    project_incompressible(g);
    advect_semi_lagrangian(g, dt);
    project_incompressible(g);

    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < GRID_CELLS; i += 4) {
        v128_t u = wasm_v128_load(&g->u[i]);
        v128_t v = wasm_v128_load(&g->v[i]);
        v128_t w = wasm_v128_load(&g->w[i]);
        v128_t q = wasm_f32x4_add(wasm_f32x4_mul(u, u),
                                  wasm_f32x4_add(wasm_f32x4_mul(v, v), wasm_f32x4_mul(w, w)));
        acc = wasm_f32x4_add(acc, q);
    }
    *out_kinetic = 0.5 * (double)(wasm_f32x4_extract_lane(acc, 0) +
                                  wasm_f32x4_extract_lane(acc, 1) +
                                  wasm_f32x4_extract_lane(acc, 2) +
                                  wasm_f32x4_extract_lane(acc, 3));
}
