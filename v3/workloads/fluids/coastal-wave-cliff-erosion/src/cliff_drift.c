#include "coastal.h"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

void coastal_init_dem(CoastalModel *m) {
    memset(m, 0, sizeof(*m));

    /*
     * Construct a 1.28 km x 800 m rocky headland & embayment coastline DEM:
     *   y in [0 .. 26]: coastal sea cliffs (z = +8m .. +26m) with protruding headlands
     *   y in [27 .. 79]: sloping continental shelf bathymetry (z = 0m down to -18m)
     */
    for (int y = 0; y < COAST_NY; ++y) {
        for (int x = 0; x < COAST_NX; ++x) {
            int idx = y * COAST_NX + x;
            float fx = (float)x / (float)COAST_NX;
            float fy = (float)y / (float)COAST_NY;

            /* Headland promontories at fx ~ 0.25 and fx ~ 0.72 */
            float h1 = expf(-((fx - 0.25f) * (fx - 0.25f)) * 90.0f);
            float h2 = expf(-((fx - 0.72f) * (fx - 0.72f)) * 75.0f);
            float n = stb_perlin_fbm_noise3(fx * 5.0f, fy * 5.0f, 0.37f, 2.0f, 0.5f, 3);
            float shore_y = 26.0f + 8.5f * h1 + 6.5f * h2 + 2.5f * n;

            float dist = (float)y - shore_y;
            float z;
            if (dist < 0.0f) {
                /* Coastal cliff plateau rising steeply from beach toe */
                z = 1.5f + 16.0f * (1.0f - expf(dist * 0.22f)) + 2.2f * n;
                m->sediment[idx] = 0.25f;
            } else {
                /* Gently sloping shoreface bathymetry with offshore sandbar */
                float bar = 1.2f * expf(-((dist - 11.0f) * (dist - 11.0f)) * 0.04f);
                z = -0.34f * dist + bar + 0.45f * n;
                m->sediment[idx] = 1.8f;
            }

            m->elev[idx] = z;
            /* Hard basalt/granite headlands vs softer sandstone bays */
            float hard_noise = stb_perlin_noise3(fx * 8.0f + 3.1f, fy * 8.0f, 1.7f, 0, 0, 0);
            m->rock_hard[idx] = 1.0f + 2.8f * (h1 + h2) + 0.4f * hard_noise;
            if (m->rock_hard[idx] < 0.45f) m->rock_hard[idx] = 0.45f;
        }
    }
}

void coastal_step_morphodynamics(CoastalModel *m, float dt_yr) {
    const float k_notch = 0.00018f;
    const float k_cerc  = 0.0085f;
    const float dx = 10.0f;

    memset(m->flux_x, 0, sizeof(m->flux_x));
    memset(m->flux_y, 0, sizeof(m->flux_y));

    /* 1. Wave-energy cliff undercutting & cantilever slump mass-wasting */
    for (int y = 1; y < COAST_NY - 1; ++y) {
        for (int x = 1; x < COAST_NX - 1; ++x) {
            int idx = y * COAST_NX + x;
            float z = m->elev[idx];
            if (z <= 0.3f) continue;

            /* Check if adjacent seaward cell (y+1, x-1, x+1) experiences wave attack */
            float sea_diss = 0.0f;
            if (m->elev[(y + 1) * COAST_NX + x] <= 0.25f) sea_diss += m->wave_diss[(y + 1) * COAST_NX + x];
            if (m->elev[y * COAST_NX + x - 1] <= 0.25f)   sea_diss += 0.6f * m->wave_diss[y * COAST_NX + x - 1];
            if (m->elev[y * COAST_NX + x + 1] <= 0.25f)   sea_diss += 0.6f * m->wave_diss[y * COAST_NX + x + 1];

            if (sea_diss > 0.0f) {
                float notch_inc = (k_notch * sea_diss * dt_yr) / m->rock_hard[idx];
                m->notch_depth[idx] += notch_inc;

                /* Critical overhang failure threshold scales with sqrt(rock_hard) */
                float crit_notch = 1.6f * sqrtf(m->rock_hard[idx]);
                if (m->notch_depth[idx] >= crit_notch) {
                    float slump_drop = 0.45f * z;
                    m->elev[idx] -= slump_drop;
                    m->notch_depth[idx] *= 0.2f;
                    m->cliff_slumps++;
                    m->total_eroded_vol += (double)(slump_drop * dx * dx);
                    /* Deposit talus/sediment at seaward cliff toe */
                    int toe = (y + 1) * COAST_NX + x;
                    m->sediment[toe] += slump_drop * 0.38f;
                    m->elev[toe]     += slump_drop * 0.38f;
                }
            }
        }
    }

    /* 2. CERC longshore sediment transport flux Qs ~ H_b^(5/2) * sin(2 * alpha_b) */
    for (int y = 1; y < COAST_NY - 2; ++y) {
        for (int x = 1; x < COAST_NX - 1; ++x) {
            int idx = y * COAST_NX + x;
            float z = m->elev[idx];
            if (z < -6.0f || z > 1.8f) continue;

            float hb = m->wave_h[idx];
            if (hb <= 0.05f) continue;

            /* Local bathymetric contour orientation (normal = -grad(elev)) */
            float dzdx = (m->elev[idx + 1] - m->elev[idx - 1]) / (2.0f * dx);
            float dzdy = (m->elev[(y + 1) * COAST_NX + x] - m->elev[(y - 1) * COAST_NX + x]) / (2.0f * dx);
            float shore_ang = (float)atan2((double)(-dzdx), (double)(dzdy + 1e-5f));
            float alpha_b = m->wave_ang[idx] - shore_ang;

            float hb25 = hb * hb * sqrtf(hb);
            float qs = k_cerc * hb25 * sinf(2.0f * alpha_b) * dt_yr;
            /* Limit flux by available mobile sediment */
            float avail = m->sediment[idx] * 0.45f;
            if (qs > avail) qs = avail;
            if (qs < -avail) qs = -avail;

            m->flux_x[idx] = qs;
            /* Cross-shore onshore/offshore bar migration */
            float eq_slope = (z > -1.5f) ? 0.08f : -0.04f;
            m->flux_y[idx] = 0.25f * qs * eq_slope;
        }
    }

    /* 3. Conservative finite-volume sediment & spit elevation update */
    for (int y = 2; y < COAST_NY - 2; ++y) {
        for (int x = 2; x < COAST_NX - 2; ++x) {
            int idx = y * COAST_NX + x;
            float qx_in  = (m->flux_x[idx - 1] > 0.0f ? m->flux_x[idx - 1] : 0.0f)
                         - (m->flux_x[idx + 1] < 0.0f ? m->flux_x[idx + 1] : 0.0f);
            float qx_out = fabsf(m->flux_x[idx]);
            float qy_net = m->flux_y[(y - 1) * COAST_NX + x] - m->flux_y[idx];

            float ds = (qx_in - qx_out + qy_net);
            if (m->sediment[idx] + ds < 0.0f) ds = -m->sediment[idx];
            m->sediment[idx] += ds;
            m->elev[idx] += ds;
            if (ds > 0.0f && m->elev[idx] > -0.5f && m->elev[idx] < 2.2f) {
                m->total_spit_vol += (double)(ds * dx * dx);
            }
        }
    }

    /* 4. Vectorized subaqueous wave-base sediment diffusion (relaxed_madd) */
    const v128_t vc = wasm_f32x4_splat(0.92f);
    const v128_t vn = wasm_f32x4_splat(0.02f);
    const v128_t z_zero = wasm_f32x4_splat(0.0f);
    for (int y = 2; y < COAST_NY - 2; ++y) {
        float *erow = &m->elev[y * COAST_NX];
        float *eprev = &m->elev[(y - 1) * COAST_NX];
        float *enext = &m->elev[(y + 1) * COAST_NX];
        float *srow = &m->scratch[y * COAST_NX];
        for (int x = 4; x <= COAST_NX - 8; x += 4) {
            v128_t v0 = wasm_v128_load(&erow[x]);
            v128_t sum_nb = wasm_f32x4_add(
                wasm_f32x4_add(wasm_v128_load(&erow[x - 1]), wasm_v128_load(&erow[x + 1])),
                wasm_f32x4_add(wasm_v128_load(&eprev[x]), wasm_v128_load(&enext[x]))
            );
            v128_t diffused = wasm_f32x4_relaxed_madd(v0, vc, wasm_f32x4_mul(sum_nb, vn));
            /* Apply diffusion only to submerged seabed (elev < 0) via relaxed_laneselect */
            v128_t mask = wasm_f32x4_lt(v0, z_zero);
            v128_t res = wasm_i32x4_relaxed_laneselect(diffused, v0, mask);
            wasm_v128_store(&srow[x], res);
        }
        for (int x = 4; x <= COAST_NX - 8; ++x) {
            erow[x] = srow[x];
        }
    }
}

void coastal_run_epochs_tail(CoastalModel *m, int epoch, int total_epochs) {
    if (epoch >= total_epochs) return;

    /* Deterministic multi-storm wave climate sequence (oblique swell + winter gales) */
    float phase = (float)epoch * 0.27f;
    float h0 = 2.1f + 1.15f * sinf(phase) + 0.55f * cosf(phase * 2.3f);
    if (h0 < 0.8f) h0 = 0.8f;
    float period_s = 8.5f + 2.5f * cosf(phase * 0.7f);
    float theta0 = 0.38f + 0.26f * sinf(phase * 0.45f); /* Oblique wave approach for spit drift */

    coastal_propagate_waves(m, h0, period_s, theta0);
    coastal_step_morphodynamics(m, 2.5f);

    __attribute__((musttail)) return coastal_run_epochs_tail(m, epoch + 1, total_epochs);
}
