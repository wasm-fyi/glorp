#include "thermal_lbm.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static const int CX9[TLBM_Q9] = {0, 1, 0, -1, 0, 1, -1, -1, 1};
static const int CY9[TLBM_Q9] = {0, 0, 1, 0, -1, 1, 1, -1, -1};
static const int OPP9[TLBM_Q9] = {0, 3, 4, 1, 2, 7, 8, 5, 6};
static const float W9[TLBM_Q9] = {
    4.0f / 9.0f,
    1.0f / 9.0f, 1.0f / 9.0f, 1.0f / 9.0f, 1.0f / 9.0f,
    1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f
};

static const int CX5[TLBM_Q5] = {0, 1, 0, -1, 0};
static const int CY5[TLBM_Q5] = {0, 0, 1, 0, -1};
static const int OPP5[TLBM_Q5] = {0, 3, 4, 1, 2};
static const float W5[TLBM_Q5] = {
    1.0f / 3.0f, 1.0f / 6.0f, 1.0f / 6.0f, 1.0f / 6.0f, 1.0f / 6.0f
};

/* Pr = 0.71, tau_f = 0.62 -> nu = 0.04, alpha = nu / Pr = 0.0563 -> tau_g = 0.669 */
static const float TAU_F = 0.62f;
static const float OMEGA_F = 1.0f / 0.62f;
static const float TAU_G = 0.669014f;
static const float OMEGA_G = 1.0f / 0.669014f;
static const float G_BETA = 0.0014f;
static const float T_REF = 0.5f;

bool tlbm_init(ThermalLBM *sim) {
    sim->f = (float *)glorp_malloc(sizeof(float) * TLBM_Q9 * TLBM_NCELLS);
    sim->f_next = (float *)glorp_malloc(sizeof(float) * TLBM_Q9 * TLBM_NCELLS);
    sim->g = (float *)glorp_malloc(sizeof(float) * TLBM_Q5 * TLBM_NCELLS);
    sim->g_next = (float *)glorp_malloc(sizeof(float) * TLBM_Q5 * TLBM_NCELLS);
    sim->rho = (float *)glorp_malloc(sizeof(float) * TLBM_NCELLS);
    sim->ux = (float *)glorp_malloc(sizeof(float) * TLBM_NCELLS);
    sim->uy = (float *)glorp_malloc(sizeof(float) * TLBM_NCELLS);
    sim->temp = (float *)glorp_malloc(sizeof(float) * TLBM_NCELLS);
    sim->solid = (uint8_t *)glorp_malloc(sizeof(uint8_t) * TLBM_NCELLS);

    if (!sim->f || !sim->f_next || !sim->g || !sim->g_next ||
        !sim->rho || !sim->ux || !sim->uy || !sim->temp || !sim->solid) {
        return false;
    }

    memset(sim->solid, 0, TLBM_NCELLS);

    /* Top cold wall (y = NY-1) & bottom hot plate (y = 0) with 3 heat-sink fins */
    for (int x = 0; x < TLBM_NX; ++x) {
        sim->solid[x] = 1;
        sim->solid[(TLBM_NY - 1) * TLBM_NX + x] = 2;
    }
    for (int y = 1; y <= 5; ++y) {
        sim->solid[y * TLBM_NX + 16] = 1;
        sim->solid[y * TLBM_NX + 32] = 1;
        sim->solid[y * TLBM_NX + 48] = 1;
    }

    uint64_t rng = 0x52424C424D323036ULL;
    for (int y = 0; y < TLBM_NY; ++y) {
        float t_lin = 1.0f - (float)y / (float)(TLBM_NY - 1);
        for (int x = 0; x < TLBM_NX; ++x) {
            int idx = y * TLBM_NX + x;
            float t0 = t_lin;
            if (sim->solid[idx] == 1) {
                t0 = 1.0f;
            } else if (sim->solid[idx] == 2) {
                t0 = 0.0f;
            } else {
                uint64_t r = glorp_splitmix64(&rng);
                float pert = ((float)(r & 0xFFFFu) / 65535.0f - 0.5f) * 0.05f;
                /* Seed Rayleigh-Benard convective wavelengths */
                t0 += pert + 0.04f * sinf(6.2831853f * (float)x / 32.0f) * sinf(3.1415926f * (float)y / (float)(TLBM_NY - 1));
                if (t0 < 0.0f) t0 = 0.0f;
                if (t0 > 1.0f) t0 = 1.0f;
            }
            sim->rho[idx] = 1.0f;
            sim->ux[idx] = 0.0f;
            sim->uy[idx] = 0.0f;
            sim->temp[idx] = t0;

            for (int q = 0; q < TLBM_Q9; ++q) {
                sim->f[q * TLBM_NCELLS + idx] = W9[q];
            }
            for (int q = 0; q < TLBM_Q5; ++q) {
                sim->g[q * TLBM_NCELLS + idx] = W5[q] * t0;
            }
        }
    }

    memcpy(sim->f_next, sim->f, sizeof(float) * TLBM_Q9 * TLBM_NCELLS);
    memcpy(sim->g_next, sim->g, sizeof(float) * TLBM_Q5 * TLBM_NCELLS);
    return true;
}

static void collide_momentum_and_thermal(ThermalLBM *sim) {
    const v128_t one_v = wasm_f32x4_splat(1.0f);
    const v128_t half_v = wasm_f32x4_splat(0.5f);
    const v128_t c1_5 = wasm_f32x4_splat(1.5f);
    const v128_t c3 = wasm_f32x4_splat(3.0f);
    const v128_t c4_5 = wasm_f32x4_splat(4.5f);
    const v128_t omega_f = wasm_f32x4_splat(OMEGA_F);
    const v128_t one_m_of = wasm_f32x4_splat(1.0f - OMEGA_F);
    const v128_t guo_factor = wasm_f32x4_splat(1.0f - 0.5f * OMEGA_F);
    const v128_t omega_g = wasm_f32x4_splat(OMEGA_G);
    const v128_t one_m_og = wasm_f32x4_splat(1.0f - OMEGA_G);
    const v128_t gbeta_v = wasm_f32x4_splat(G_BETA);
    const v128_t tref_v = wasm_f32x4_splat(T_REF);
    const v128_t min_rho = wasm_f32x4_splat(0.2f);
    const v128_t max_u = wasm_f32x4_splat(0.22f);
    const v128_t min_u = wasm_f32x4_splat(-0.22f);

    for (int y = 1; y < TLBM_NY - 1; ++y) {
        for (int x = 0; x < TLBM_NX; x += 4) {
            int idx = y * TLBM_NX + x;

            v128_t f0 = wasm_v128_load(&sim->f[0 * TLBM_NCELLS + idx]);
            v128_t f1 = wasm_v128_load(&sim->f[1 * TLBM_NCELLS + idx]);
            v128_t f2 = wasm_v128_load(&sim->f[2 * TLBM_NCELLS + idx]);
            v128_t f3 = wasm_v128_load(&sim->f[3 * TLBM_NCELLS + idx]);
            v128_t f4 = wasm_v128_load(&sim->f[4 * TLBM_NCELLS + idx]);
            v128_t f5 = wasm_v128_load(&sim->f[5 * TLBM_NCELLS + idx]);
            v128_t f6 = wasm_v128_load(&sim->f[6 * TLBM_NCELLS + idx]);
            v128_t f7 = wasm_v128_load(&sim->f[7 * TLBM_NCELLS + idx]);
            v128_t f8 = wasm_v128_load(&sim->f[8 * TLBM_NCELLS + idx]);

            v128_t rho = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_add(f0, f1), wasm_f32x4_add(f2, f3)),
                wasm_f32x4_add(wasm_f32x4_add(f4, f5), wasm_f32x4_add(f6, wasm_f32x4_add(f7, f8)))
            );
            rho = wasm_f32x4_max(rho, min_rho);
            v128_t inv_rho = wasm_f32x4_div(one_v, rho);

            v128_t g0 = wasm_v128_load(&sim->g[0 * TLBM_NCELLS + idx]);
            v128_t g1 = wasm_v128_load(&sim->g[1 * TLBM_NCELLS + idx]);
            v128_t g2 = wasm_v128_load(&sim->g[2 * TLBM_NCELLS + idx]);
            v128_t g3 = wasm_v128_load(&sim->g[3 * TLBM_NCELLS + idx]);
            v128_t g4 = wasm_v128_load(&sim->g[4 * TLBM_NCELLS + idx]);
            v128_t T = wasm_f32x4_add(g0, wasm_f32x4_add(wasm_f32x4_add(g1, g2), wasm_f32x4_add(g3, g4)));

            v128_t fy = wasm_f32x4_mul(rho, wasm_f32x4_mul(gbeta_v, wasm_f32x4_sub(T, tref_v)));

            v128_t px = wasm_f32x4_sub(
                wasm_f32x4_add(f1, wasm_f32x4_add(f5, f8)),
                wasm_f32x4_add(f3, wasm_f32x4_add(f6, f7))
            );
            v128_t py = wasm_f32x4_sub(
                wasm_f32x4_add(f2, wasm_f32x4_add(f5, f6)),
                wasm_f32x4_add(f4, wasm_f32x4_add(f7, f8))
            );

            v128_t ux = wasm_f32x4_mul(px, inv_rho);
            v128_t uy = wasm_f32x4_mul(wasm_f32x4_add(py, wasm_f32x4_mul(half_v, fy)), inv_rho);
            ux = wasm_f32x4_max(min_u, wasm_f32x4_min(max_u, ux));
            uy = wasm_f32x4_max(min_u, wasm_f32x4_min(max_u, uy));

            wasm_v128_store(&sim->rho[idx], rho);
            wasm_v128_store(&sim->ux[idx], ux);
            wasm_v128_store(&sim->uy[idx], uy);
            wasm_v128_store(&sim->temp[idx], T);

            v128_t u2 = wasm_f32x4_mul(c1_5, wasm_f32x4_add(wasm_f32x4_mul(ux, ux), wasm_f32x4_mul(uy, uy)));

            /* D2Q9 BGK collision + Guo buoyancy forcing (Fx = 0) */
            for (int q = 0; q < TLBM_Q9; ++q) {
                v128_t w = wasm_f32x4_splat(W9[q]);
                v128_t cx = wasm_f32x4_splat((float)CX9[q]);
                v128_t cy = wasm_f32x4_splat((float)CY9[q]);
                v128_t cu = wasm_f32x4_add(wasm_f32x4_mul(cx, ux), wasm_f32x4_mul(cy, uy));
                v128_t feq = wasm_f32x4_mul(
                    wasm_f32x4_mul(w, rho),
                    wasm_f32x4_sub(
                        wasm_f32x4_add(one_v, wasm_f32x4_mul(c3, cu)),
                        wasm_f32x4_sub(u2, wasm_f32x4_mul(c4_5, wasm_f32x4_mul(cu, cu)))
                    )
                );
                /* Guo forcing term: w * (1 - 0.5*omega) * (3*(cy - uy) + 9*cu*cy) * fy */
                v128_t s_y = wasm_f32x4_add(
                    wasm_f32x4_mul(c3, wasm_f32x4_sub(cy, uy)),
                    wasm_f32x4_mul(wasm_f32x4_splat(9.0f), wasm_f32x4_mul(cu, cy))
                );
                v128_t force_q = wasm_f32x4_mul(w, wasm_f32x4_mul(guo_factor, wasm_f32x4_mul(s_y, fy)));
                v128_t fq = wasm_v128_load(&sim->f[q * TLBM_NCELLS + idx]);
                v128_t f_post = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_f32x4_mul(one_m_of, fq), wasm_f32x4_mul(omega_f, feq)),
                    force_q
                );
                wasm_v128_store(&sim->f[q * TLBM_NCELLS + idx], f_post);
            }

            /* D2Q5 thermal BGK collision: g_eq = w_q * T * (1 + 3 * c_q . u) */
            for (int q = 0; q < TLBM_Q5; ++q) {
                v128_t w = wasm_f32x4_splat(W5[q]);
                v128_t cx = wasm_f32x4_splat((float)CX5[q]);
                v128_t cy = wasm_f32x4_splat((float)CY5[q]);
                v128_t cu = wasm_f32x4_add(wasm_f32x4_mul(cx, ux), wasm_f32x4_mul(cy, uy));
                v128_t geq = wasm_f32x4_mul(
                    wasm_f32x4_mul(w, T),
                    wasm_f32x4_add(one_v, wasm_f32x4_mul(c3, cu))
                );
                v128_t gq = wasm_v128_load(&sim->g[q * TLBM_NCELLS + idx]);
                v128_t g_post = wasm_f32x4_add(wasm_f32x4_mul(one_m_og, gq), wasm_f32x4_mul(omega_g, geq));
                wasm_v128_store(&sim->g[q * TLBM_NCELLS + idx], g_post);
            }
        }
    }
}

static void stream_and_bc(ThermalLBM *sim) {
    for (int y = 0; y < TLBM_NY; ++y) {
        for (int x = 0; x < TLBM_NX; ++x) {
            int idx = y * TLBM_NX + x;
            if (sim->solid[idx]) continue;

            for (int q = 0; q < TLBM_Q9; ++q) {
                int nx = (x + CX9[q]) & (TLBM_NX - 1);
                int ny = y + CY9[q];
                if (ny < 0 || ny >= TLBM_NY) {
                    sim->f_next[OPP9[q] * TLBM_NCELLS + idx] = sim->f[q * TLBM_NCELLS + idx];
                    continue;
                }
                int nidx = ny * TLBM_NX + nx;
                if (sim->solid[nidx]) {
                    sim->f_next[OPP9[q] * TLBM_NCELLS + idx] = sim->f[q * TLBM_NCELLS + idx];
                } else {
                    sim->f_next[q * TLBM_NCELLS + nidx] = sim->f[q * TLBM_NCELLS + idx];
                }
            }

            for (int q = 0; q < TLBM_Q5; ++q) {
                int nx = (x + CX5[q]) & (TLBM_NX - 1);
                int ny = y + CY5[q];
                if (ny < 0 || ny >= TLBM_NY) {
                    float tw = (ny < 0) ? 1.0f : 0.0f;
                    sim->g_next[OPP5[q] * TLBM_NCELLS + idx] =
                        -sim->g[q * TLBM_NCELLS + idx] + 2.0f * W5[q] * tw;
                    continue;
                }
                int nidx = ny * TLBM_NX + nx;
                if (sim->solid[nidx]) {
                    float tw = (sim->solid[nidx] == 1) ? 1.0f : 0.0f;
                    sim->g_next[OPP5[q] * TLBM_NCELLS + idx] =
                        -sim->g[q * TLBM_NCELLS + idx] + 2.0f * W5[q] * tw;
                } else {
                    sim->g_next[q * TLBM_NCELLS + nidx] = sim->g[q * TLBM_NCELLS + idx];
                }
            }
        }
    }

    /* Use bulk-memory memcpy to advance distribution arrays */
    memcpy(sim->f, sim->f_next, sizeof(float) * TLBM_Q9 * TLBM_NCELLS);
    memcpy(sim->g, sim->g_next, sizeof(float) * TLBM_Q5 * TLBM_NCELLS);
}

void tlbm_step(ThermalLBM *sim, int steps) {
    for (int s = 0; s < steps; ++s) {
        collide_momentum_and_thermal(sim);
        stream_and_bc(sim);
    }
    /* Refresh final macroscopic state */
    for (int y = 1; y < TLBM_NY - 1; ++y) {
        for (int x = 0; x < TLBM_NX; ++x) {
            int idx = y * TLBM_NX + x;
            if (sim->solid[idx]) {
                sim->ux[idx] = 0.0f;
                sim->uy[idx] = 0.0f;
                sim->temp[idx] = (sim->solid[idx] == 1) ? 1.0f : 0.0f;
                continue;
            }
            float r = 0.0f, px = 0.0f, py = 0.0f, t = 0.0f;
            for (int q = 0; q < TLBM_Q9; ++q) {
                float v = sim->f[q * TLBM_NCELLS + idx];
                r += v;
                px += v * (float)CX9[q];
                py += v * (float)CY9[q];
            }
            for (int q = 0; q < TLBM_Q5; ++q) {
                t += sim->g[q * TLBM_NCELLS + idx];
            }
            sim->rho[idx] = r;
            sim->temp[idx] = t;
            sim->ux[idx] = px / r;
            sim->uy[idx] = py / r;
        }
    }
}

ThermalStats tlbm_stats(const ThermalLBM *sim) {
    ThermalStats st;
    memset(&st, 0, sizeof(st));
    uint64_t h = glorp_fnv1a64_init();
    int fluid_count = 0;
    float sum_t = 0.0f;
    float sum_heat_flux = 0.0f;

    for (int y = 1; y < TLBM_NY - 1; ++y) {
        for (int x = 0; x < TLBM_NX; ++x) {
            int idx = y * TLBM_NX + x;
            if (sim->solid[idx]) continue;
            fluid_count++;
            float t = sim->temp[idx];
            float u = sim->ux[idx];
            float v = sim->uy[idx];
            float spd2 = u * u + v * v;
            sum_t += t;
            st.kinetic_energy += 0.5f * sim->rho[idx] * spd2;
            float spd = sqrtf(spd2);
            if (spd > st.max_speed) st.max_speed = spd;
            /* Local convective + conductive vertical heat flux */
            sum_heat_flux += v * t;

            int32_t qt = (int32_t)(t * 10000.0f);
            int32_t qu = (int32_t)(u * 100000.0f);
            int32_t qv = (int32_t)(v * 100000.0f);
            uint64_t packed = ((uint64_t)(uint32_t)qt << 32) ^
                              ((uint64_t)(uint32_t)qu << 16) ^
                              (uint64_t)(uint32_t)qv;
            h = glorp_fnv1a64_u64(h, packed);
        }
    }

    st.mean_temp = sum_t / (float)fluid_count;
    float grad_top = 0.0f;
    for (int x = 0; x < TLBM_NX; ++x) {
        grad_top += sim->temp[(TLBM_NY - 2) * TLBM_NX + x];
    }
    grad_top /= (float)TLBM_NX;
    st.nusselt = 1.0f + (sum_heat_flux / (float)fluid_count) * (float)(TLBM_NY - 2) / 0.0563f + grad_top;
    st.checksum = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(st.nusselt * 1000.0f));
    return st;
}
