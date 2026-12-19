#include "soil_types.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static const SoilHorizonParams kHorizons[3] = {
    // Sand: alpha=14.5/m, n=2.68, theta_r=0.045, theta_s=0.43, Ks=0.297 m/hr
    { 14.5f, 2.68f, 0.045f, 0.430f, 0.297f, 1e-4f },
    // Loam: alpha=3.6/m, n=1.56, theta_r=0.078, theta_s=0.43, Ks=0.0104 m/hr
    {  3.6f, 1.56f, 0.078f, 0.430f, 0.025f, 2e-4f },
    // Clay: alpha=0.8/m, n=1.09, theta_r=0.068, theta_s=0.38, Ks=0.0045 m/hr
    {  0.8f, 1.25f, 0.068f, 0.380f, 0.006f, 3e-4f }
};

void soil_init_domain(SoilGrid &g) {
    g.soil_kind = (int32_t *)glorp_malloc((size_t)R_TOTAL * sizeof(int32_t));
    g.ks_scale  = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.psi       = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.psi_prev  = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.theta_n   = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.theta_k   = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cap_c     = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cond_k    = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.root_sink = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));

    g.adiag     = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.axp       = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.ayp       = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.azp       = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.rhs       = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.dpsi      = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cg_r      = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cg_z      = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cg_p      = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));
    g.cg_ap     = (float *)glorp_malloc((size_t)R_TOTAL * sizeof(float));

    g.total_picard_iters = 0;
    g.total_cg_iters = 0;
    g.cutbacks = 0;
    g.cumulative_infil = 0.0f;

    for (int32_t z = 0; z < R_NZ; z++) {
        // z=0 is bottom water-table boundary, z=R_NZ-1 is soil surface
        float elev = (float)z * R_DX;
        float depth = (float)(R_NZ - 1 - z) * R_DX;
        for (int32_t y = 0; y < R_NY; y++) {
            float fy = (float)y * R_DX;
            for (int32_t x = 0; x < R_NX; x++) {
                float fx = (float)x * R_DX;
                int32_t id = r_idx(x, y, z);

                float nval = stb_perlin_noise3(fx * 3.5f, fy * 3.5f, elev * 3.5f, 0, 0, 0);
                int32_t kind = SOIL_LOAM;
                if (depth < 0.36f + 0.08f * nval) {
                    kind = SOIL_LOAM;
                } else if (depth < 0.82f + 0.12f * nval &&
                           ((fx - 0.54f) * (fx - 0.54f) + (fy - 0.54f) * (fy - 0.54f) < 0.18f)) {
                    kind = SOIL_CLAY;
                } else {
                    kind = SOIL_SAND;
                }
                g.soil_kind[id] = kind;
                g.ks_scale[id] = 1.0f + 0.35f * nval;

                // Initial hydrostatic-plus-dry-top suction profile
                float psi0 = (z == 0) ? 0.0f : (-0.35f - 2.6f * (elev / (R_NZ * R_DX)));
                g.psi[id] = psi0;
                g.psi_prev[id] = psi0;
            }
        }
    }

    soil_update_constitutive(g);
    for (int32_t i = 0; i < R_TOTAL; i++) {
        g.theta_n[i] = g.theta_k[i];
    }
}

void soil_update_constitutive(SoilGrid &g) {
    for (int32_t z = 0; z < R_NZ; z++) {
        float depth = (float)(R_NZ - 1 - z) * R_DX;
        for (int32_t y = 0; y < R_NY; y++) {
            for (int32_t x = 0; x < R_NX; x++) {
                int32_t id = r_idx(x, y, z);
                int32_t kind = g.soil_kind[id];
                const SoilHorizonParams &hp = kHorizons[kind];
                float psi = g.psi[id];

                // Dispatch effective saturation via Wasm 3.0 typed-function-reference
                float se = richards_eval_se(kind, psi, hp.alpha, hp.n);
                if (se < 0.005f) se = 0.005f;
                if (se > 1.0f) se = 1.0f;

                float m = 1.0f - 1.0f / hp.n;
                float theta = hp.theta_r + (hp.theta_s - hp.theta_r) * se;
                g.theta_k[id] = theta;

                // Mualem hydraulic conductivity K(Se)
                float se_1m = powf(se, 1.0f / m);
                float term = 1.0f - powf(1.0f - se_1m, m);
                float kr = sqrtf(se) * term * term;
                if (kr < 1e-4f) kr = 1e-4f;
                g.cond_k[id] = hp.ks * g.ks_scale[id] * kr;

                // Analytical Van Genuchten specific moisture capacity C(psi) = d(theta)/d(psi)
                float cap = hp.ss * (theta / hp.theta_s);
                if (psi < -1e-4f) {
                    float ap = hp.alpha * fabsf(psi);
                    float apn = powf(ap, hp.n);
                    float dse_dpsi = hp.alpha * hp.n * m * powf(ap, hp.n - 1.0f) /
                                     powf(1.0f + apn, m + 1.0f);
                    cap += (hp.theta_s - hp.theta_r) * dse_dpsi;
                }
                g.cap_c[id] = cap;

                // Feddes root water uptake sink in upper 0.48 m root zone
                float sink = 0.0f;
                if (depth > 0.03f && depth < 0.48f) {
                    float r_dist = (1.0f - depth / 0.48f);
                    float feddes = 0.0f;
                    if (psi > -0.1f) feddes = 0.1f;
                    else if (psi > -4.0f) feddes = 1.0f;
                    else if (psi > -15.0f) feddes = (psi + 15.0f) / 11.0f;
                    sink = 0.012f * r_dist * feddes;
                }
                g.root_sink[id] = sink;
            }
        }
    }
}

float soil_total_moisture(const SoilGrid &g) {
    float sum = 0.0f;
    float dv = R_DX * R_DX * R_DX;
    for (int32_t i = 0; i < R_TOTAL; i++) {
        sum += g.theta_k[i] * dv;
    }
    return sum;
}
