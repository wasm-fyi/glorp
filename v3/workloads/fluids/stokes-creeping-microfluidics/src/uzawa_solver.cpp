#include "stokes_types.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline int cidx(int i, int j) { return j * NX + i; }
static inline int uidx(int i, int j) { return j * (NX + 1) + i; }
static inline int vidx(int i, int j) { return j * NX + i; }

static bool is_channel_fluid(int i, int j) {
    if (i < 0 || i >= NX || j < 0 || j >= NY) return false;
    // Main horizontal channel up to bifurcation (x in [0, 44), y in [18, 28))
    if (i < 44 && j >= 18 && j < 28) return true;
    // Vertical T-junction side-inlet channel (x in [16, 24), y in [28, 48))
    if (i >= 16 && i < 24 && j >= 28 && j < NY) return true;
    // Bifurcated Y-sorting outlets for x >= 44
    if (i >= 44) {
        int dx = i - 44;
        int shift = (dx * 6) / 20; // expands smoothly into two branches
        int up_lo = 24 + shift / 2;
        int up_hi = 30 + shift;
        int dn_lo = 16 - shift;
        int dn_hi = 22 - shift / 2;
        if (j >= up_lo && j < up_hi) return true;
        if (j >= dn_lo && j < dn_hi) return true;
    }
    return false;
}

void build_microfluidic_tjunction(StokesGrid *g) {
    memset(g, 0, sizeof(StokesGrid));

    for (int j = 0; j < NY; j++) {
        for (int i = 0; i < NX; i++) {
            int c = cidx(i, j);
            bool fl = is_channel_fluid(i, j);
            g->fluid[c] = fl ? 1u : 0u;
            if (fl) {
                // Micro-fabricated PDMS wall roughness / electro-osmotic zeta potential
                float nx = (float)i * 0.14f;
                float ny = (float)j * 0.14f;
                float n = stb_perlin_noise3(nx, ny, 0.37f, 0, 0, 0);
                g->zeta[c] = 1.0f + 0.18f * n;
                // Gentle herringbone groove drag near bottom/top channel walls
                float groove = 0.0f;
                if (i >= 26 && i < 42 && (j == 18 || j == 27)) {
                    groove = 0.25f * (1.0f + n);
                }
                g->porosity[c] = 1.0f - groove;
            } else {
                g->zeta[c] = 0.0f;
                g->porosity[c] = 0.0f;
            }
        }
    }

    // Active interior staggered u-faces (between cell i-1 and cell i)
    for (int j = 0; j < NY; j++) {
        for (int i = 0; i <= NX; i++) {
            int u_i = uidx(i, j);
            bool left_f = (i > 0) ? (g->fluid[cidx(i - 1, j)] != 0) : false;
            bool right_f = (i < NX) ? (g->fluid[cidx(i, j)] != 0) : false;
            bool active = left_f && right_f;
            g->u_free[u_i] = active ? 1u : 0u;
            g->u_mask_f[u_i] = active ? 1.0f : 0.0f;
        }
    }

    // Active interior staggered v-faces (between cell j-1 and cell j)
    for (int j = 0; j <= NY; j++) {
        for (int i = 0; i < NX; i++) {
            int v_i = vidx(i, j);
            bool bot_f = (j > 0) ? (g->fluid[cidx(i, j - 1)] != 0) : false;
            bool top_f = (j < NY) ? (g->fluid[cidx(i, j)] != 0) : false;
            bool active = bot_f && top_f;
            g->v_free[v_i] = active ? 1u : 0u;
            g->v_mask_f[v_i] = active ? 1.0f : 0.0f;
        }
    }

    // Upload channel geometry & roughness slabs to Wasm 3.0 auxiliary memory 1 ($slab_geom)
    geom_upload(GEOM_POROSITY_OFF, g->porosity, (uint32_t)(NCELLS * sizeof(float)));
    geom_upload(GEOM_ZETA_OFF, g->zeta, (uint32_t)(NCELLS * sizeof(float)));
    geom_upload(GEOM_U_MASK_OFF, g->u_mask_f, (uint32_t)(NU * sizeof(float)));
    geom_upload(GEOM_V_MASK_OFF, g->v_mask_f, (uint32_t)(NV * sizeof(float)));
}

void configure_sorting_phase(StokesGrid *g, int phase) {
    memset(g->u, 0, sizeof(g->u));
    memset(g->v, 0, sizeof(g->v));
    memset(g->p, 0, sizeof(g->p));
    memset(g->fx, 0, sizeof(g->fx));
    memset(g->fy, 0, sizeof(g->fy));

    // Fetch geometry masks back from $slab_geom to exercise cross-memory transfers
    geom_fetch(g->u_mask_f, GEOM_U_MASK_OFF, (uint32_t)(NU * sizeof(float)));
    geom_fetch(g->v_mask_f, GEOM_V_MASK_OFF, (uint32_t)(NV * sizeof(float)));

    // Main channel Poiseuille parabolic inflow at i = 0, j in [18, 28)
    for (int j = 18; j < 28; j++) {
        float y_rel = ((float)(j - 18) + 0.5f) / 10.0f; // [0, 1]
        float para = 4.0f * y_rel * (1.0f - y_rel);
        g->u[uidx(0, j)] = 1.25f * para;
    }

    // Side T-junction vertical inflow at j = NY, i in [16, 24)
    float side_amp = (phase == 1) ? -0.85f : -1.35f;
    for (int i = 16; i < 24; i++) {
        float x_rel = ((float)(i - 16) + 0.5f) / 8.0f;
        float para = 4.0f * x_rel * (1.0f - x_rel);
        g->v[vidx(i, NY)] = side_amp * para;
    }

    // Outflow Neumann/flux-balanced profiles at i = NX
    float upper_bias = (phase == 1) ? 0.55f : 0.85f;
    float lower_bias = (phase == 1) ? 0.70f : 0.40f;
    for (int j = 0; j < NY; j++) {
        if (g->fluid[cidx(NX - 1, j)]) {
            float u_out = (j >= 23) ? upper_bias : lower_bias;
            g->u[uidx(NX, j)] = u_out;
        }
    }

    // Electro-osmotic & dielectrophoretic body forces modulated by zeta slab
    for (int j = 1; j < NY - 1; j++) {
        for (int i = 1; i < NX; i++) {
            int ui = uidx(i, j);
            if (g->u_free[ui]) {
                float z = geom_read_f32(GEOM_ZETA_OFF + (uint32_t)(cidx(i, j) * 4));
                g->fx[ui] = 0.6f * z;
            }
        }
    }
    if (phase == 2) {
        // Sorting electrode lateral force upstream of bifurcation (x in [34, 43))
        for (int j = 18; j < 28; j++) {
            for (int i = 34; i < 43; i++) {
                int vi = vidx(i, j);
                if (g->v_free[vi]) {
                    g->fy[vi] = 1.45f;
                }
            }
        }
    }
}

static float simd_dot_f32(const float *a, const float *b, int n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    float s = tmp[0] + tmp[1] + tmp[2] + tmp[3];
    for (; i < n; i++) s += a[i] * b[i];
    return s;
}

static void relax_momentum_u(StokesGrid *g, int sweeps, float omega) {
    const float inv_dx2 = 1.0f / (DX * DX);
    const float inv_dy2 = 1.0f / (DY * DY);
    const float diag = MU_VISC * (2.0f * inv_dx2 + 2.0f * inv_dy2);
    const float inv_diag = 1.0f / diag;
    const float inv_dx = 1.0f / DX;

    for (int j = 0; j < NY; j++) {
        for (int i = 1; i < NX; i++) {
            int ui = uidx(i, j);
            if (!g->u_free[ui]) {
                g->u_rhs[ui] = 0.0f;
                continue;
            }
            float dp_dx = (g->p[cidx(i, j)] - g->p[cidx(i - 1, j)]) * inv_dx;
            g->u_rhs[ui] = g->fx[ui] - dp_dx;
        }
    }

    const v128_t v_c1 = wasm_f32x4_splat(MU_VISC * inv_dx2);
    const v128_t v_c2 = wasm_f32x4_splat(MU_VISC * inv_dy2);
    const v128_t v_invd = wasm_f32x4_splat(inv_diag);
    const v128_t v_om = wasm_f32x4_splat(omega);
    const v128_t v_1mom = wasm_f32x4_splat(1.0f - omega);

    for (int s = 0; s < sweeps; s++) {
        for (int j = 1; j < NY - 1; j++) {
            int row_off = j * (NX + 1);
            int i = 1;
            for (; i + 4 <= NX; i += 4) {
                int idx = row_off + i;
                v128_t mask = wasm_v128_load(g->u_mask_f + idx);
                v128_t u_w = wasm_v128_load(g->u + idx - 1);
                v128_t u_e = wasm_v128_load(g->u + idx + 1);
                v128_t u_s = wasm_v128_load(g->u + idx - (NX + 1));
                v128_t u_n = wasm_v128_load(g->u + idx + (NX + 1));
                v128_t rhs = wasm_v128_load(g->u_rhs + idx);
                v128_t old_u = wasm_v128_load(g->u + idx);

                v128_t sum = wasm_f32x4_relaxed_madd(v_c1, wasm_f32x4_add(u_w, u_e), rhs);
                sum = wasm_f32x4_relaxed_madd(v_c2, wasm_f32x4_add(u_s, u_n), sum);
                v128_t gs = wasm_f32x4_mul(sum, v_invd);
                v128_t upd = wasm_f32x4_relaxed_madd(v_om, gs, wasm_f32x4_mul(v_1mom, old_u));
                upd = wasm_f32x4_mul(upd, mask);
                wasm_v128_store(g->u + idx, upd);
            }
            for (; i < NX; i++) {
                int idx = row_off + i;
                if (!g->u_free[idx]) continue;
                float sum = g->u_rhs[idx]
                    + MU_VISC * inv_dx2 * (g->u[idx - 1] + g->u[idx + 1])
                    + MU_VISC * inv_dy2 * (g->u[idx - (NX + 1)] + g->u[idx + (NX + 1)]);
                g->u[idx] = (1.0f - omega) * g->u[idx] + omega * sum * inv_diag;
            }
        }
    }
}

static void relax_momentum_v(StokesGrid *g, int sweeps, float omega) {
    const float inv_dx2 = 1.0f / (DX * DX);
    const float inv_dy2 = 1.0f / (DY * DY);
    const float diag = MU_VISC * (2.0f * inv_dx2 + 2.0f * inv_dy2);
    const float inv_diag = 1.0f / diag;
    const float inv_dy = 1.0f / DY;

    for (int j = 1; j < NY; j++) {
        for (int i = 0; i < NX; i++) {
            int vi = vidx(i, j);
            if (!g->v_free[vi]) {
                g->v_rhs[vi] = 0.0f;
                continue;
            }
            float dp_dy = (g->p[cidx(i, j)] - g->p[cidx(i, j - 1)]) * inv_dy;
            g->v_rhs[vi] = g->fy[vi] - dp_dy;
        }
    }

    const v128_t v_c1 = wasm_f32x4_splat(MU_VISC * inv_dx2);
    const v128_t v_c2 = wasm_f32x4_splat(MU_VISC * inv_dy2);
    const v128_t v_invd = wasm_f32x4_splat(inv_diag);
    const v128_t v_om = wasm_f32x4_splat(omega);
    const v128_t v_1mom = wasm_f32x4_splat(1.0f - omega);

    for (int s = 0; s < sweeps; s++) {
        for (int j = 1; j < NY; j++) {
            int row_off = j * NX;
            int i = 1;
            for (; i + 4 <= NX - 1; i += 4) {
                int idx = row_off + i;
                v128_t mask = wasm_v128_load(g->v_mask_f + idx);
                v128_t v_w = wasm_v128_load(g->v + idx - 1);
                v128_t v_e = wasm_v128_load(g->v + idx + 1);
                v128_t v_s = wasm_v128_load(g->v + idx - NX);
                v128_t v_n = wasm_v128_load(g->v + idx + NX);
                v128_t rhs = wasm_v128_load(g->v_rhs + idx);
                v128_t old_v = wasm_v128_load(g->v + idx);

                v128_t sum = wasm_f32x4_relaxed_madd(v_c1, wasm_f32x4_add(v_w, v_e), rhs);
                sum = wasm_f32x4_relaxed_madd(v_c2, wasm_f32x4_add(v_s, v_n), sum);
                v128_t gs = wasm_f32x4_mul(sum, v_invd);
                v128_t upd = wasm_f32x4_relaxed_madd(v_om, gs, wasm_f32x4_mul(v_1mom, old_v));
                upd = wasm_f32x4_mul(upd, mask);
                wasm_v128_store(g->v + idx, upd);
            }
            for (; i < NX - 1; i++) {
                int idx = row_off + i;
                if (!g->v_free[idx]) continue;
                float sum = g->v_rhs[idx]
                    + MU_VISC * inv_dx2 * (g->v[idx - 1] + g->v[idx + 1])
                    + MU_VISC * inv_dy2 * (g->v[idx - NX] + g->v[idx + NX]);
                g->v[idx] = (1.0f - omega) * g->v[idx] + omega * sum * inv_diag;
            }
        }
    }
}

void solve_stokes_uzawa(StokesGrid *g, int outer_iters, int inner_sweeps, float omega_uzawa) {
    const float inv_dx = 1.0f / DX;
    const float inv_dy = 1.0f / DY;

    for (int k = 0; k < outer_iters; k++) {
        relax_momentum_u(g, inner_sweeps, 1.35f);
        relax_momentum_v(g, inner_sweeps, 1.35f);

        // Compute divergence and update pressure via Uzawa saddle-point step
        double mean_p = 0.0;
        int fluid_cnt = 0;
        for (int j = 0; j < NY; j++) {
            for (int i = 0; i < NX; i++) {
                int c = cidx(i, j);
                if (!g->fluid[c]) {
                    g->div[c] = 0.0f;
                    g->p[c] = 0.0f;
                    continue;
                }
                float du = (g->u[uidx(i + 1, j)] - g->u[uidx(i, j)]) * inv_dx;
                float dv = (g->v[vidx(i, j + 1)] - g->v[vidx(i, j)]) * inv_dy;
                float d = du + dv;
                g->div[c] = d;
                g->p[c] -= omega_uzawa * d;
                mean_p += (double)g->p[c];
                fluid_cnt++;
            }
        }

        if (fluid_cnt > 0) {
            float avg = (float)(mean_p / (double)fluid_cnt);
            v128_t v_avg = wasm_f32x4_splat(avg);
            for (int c = 0; c + 4 <= NCELLS; c += 4) {
                v128_t vp = wasm_v128_load(g->p + c);
                wasm_v128_store(g->p + c, wasm_f32x4_sub(vp, v_avg));
            }
            for (int c = 0; c < NCELLS; c++) {
                if (!g->fluid[c]) g->p[c] = 0.0f;
            }
        }

        // Accumulate divergence L2 via relaxed-SIMD dot product to guard stability
        float div2 = simd_dot_f32(g->div, g->div, NCELLS);
        if (div2 > 1.0e12f) {
            omega_uzawa *= 0.5f;
        }
    }
}

void snapshot_phase_to_slab(const StokesGrid *g, int phase) {
    if (phase == 1) {
        hist_upload(HIST_PHASE1_U_OFF, g->u, (uint32_t)(NU * sizeof(float)));
        hist_upload(HIST_PHASE1_V_OFF, g->v, (uint32_t)(NV * sizeof(float)));
        hist_upload(HIST_PHASE1_P_OFF, g->p, (uint32_t)(NCELLS * sizeof(float)));
    } else {
        hist_upload(HIST_PHASE2_U_OFF, g->u, (uint32_t)(NU * sizeof(float)));
        hist_upload(HIST_PHASE2_V_OFF, g->v, (uint32_t)(NV * sizeof(float)));
        hist_upload(HIST_PHASE2_P_OFF, g->p, (uint32_t)(NCELLS * sizeof(float)));
    }
}
