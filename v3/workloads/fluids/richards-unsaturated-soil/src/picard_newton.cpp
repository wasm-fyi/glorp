#include "soil_types.hpp"
#include <wasm_simd128.h>

static float vec_dot_relaxed(const float *a, const float *b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        acc = wasm_f32x4_relaxed_madd(wasm_v128_load(a + i), wasm_v128_load(b + i), acc);
    }
    float s = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1) +
              wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
    for (; i < n; i++) s += a[i] * b[i];
    return s;
}

static void vec_axpy_relaxed(float *y, const float *x, float alpha, int32_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(y + i, wasm_f32x4_relaxed_madd(va, wasm_v128_load(x + i), wasm_v128_load(y + i)));
    }
    for (; i < n; i++) y[i] += alpha * x[i];
}

static inline float harmonic_k(float k1, float k2) {
    return (2.0f * k1 * k2) / (k1 + k2 + 1e-12f);
}

static void apply_richards_jac(const SoilGrid &g, const float *x, float *y) {
    for (int32_t z = 0; z < R_NZ; z++) {
        for (int32_t yy = 0; yy < R_NY; yy++) {
            for (int32_t xx = 0; xx < R_NX; xx++) {
                int32_t id = r_idx(xx, yy, z);
                float sum = g.adiag[id] * x[id];
                if (xx > 0) sum += g.axp[r_idx(xx - 1, yy, z)] * x[r_idx(xx - 1, yy, z)];
                if (xx + 1 < R_NX) sum += g.axp[id] * x[r_idx(xx + 1, yy, z)];
                if (yy > 0) sum += g.ayp[r_idx(xx, yy - 1, z)] * x[r_idx(xx, yy - 1, z)];
                if (yy + 1 < R_NY) sum += g.ayp[id] * x[r_idx(xx, yy + 1, z)];
                if (z > 0) sum += g.azp[r_idx(xx, yy, z - 1)] * x[r_idx(xx, yy, z - 1)];
                if (z + 1 < R_NZ) sum += g.azp[id] * x[r_idx(xx, yy, z + 1)];
                y[id] = sum;
            }
        }
    }
}

static void solve_linear_pcg(SoilGrid &g, int32_t max_iters) {
    for (int32_t i = 0; i < R_TOTAL; i++) {
        g.dpsi[i] = 0.0f;
        g.cg_r[i] = g.rhs[i];
        float inv_d = 1.0f / (g.adiag[i] > 1e-10f ? g.adiag[i] : 1.0f);
        g.cg_z[i] = g.cg_r[i] * inv_d;
        g.cg_p[i] = g.cg_z[i];
    }
    float rz0 = vec_dot_relaxed(g.cg_r, g.cg_z, R_TOTAL);
    if (rz0 < 1e-14f) return;
    float rz = rz0;

    for (int32_t it = 0; it < max_iters; it++) {
        apply_richards_jac(g, g.cg_p, g.cg_ap);
        float pAp = vec_dot_relaxed(g.cg_p, g.cg_ap, R_TOTAL);
        if (pAp <= 1e-18f) break;

        float alpha = rz / pAp;
        vec_axpy_relaxed(g.dpsi, g.cg_p, alpha, R_TOTAL);
        vec_axpy_relaxed(g.cg_r, g.cg_ap, -alpha, R_TOTAL);
        g.total_cg_iters++;

        for (int32_t i = 0; i < R_TOTAL; i++) {
            float inv_d = 1.0f / (g.adiag[i] > 1e-10f ? g.adiag[i] : 1.0f);
            g.cg_z[i] = g.cg_r[i] * inv_d;
        }
        float rz_new = vec_dot_relaxed(g.cg_r, g.cg_z, R_TOTAL);
        if (rz_new < 1e-7f * rz0) break;

        float beta = rz_new / rz;
        for (int32_t i = 0; i < R_TOTAL; i++) {
            g.cg_p[i] = g.cg_z[i] + beta * g.cg_p[i];
        }
        rz = rz_new;
    }
}

static void assemble_picard_system(SoilGrid &g, float dt, float flux_top, float l_stab) {
    float inv_dx2 = 1.0f / (R_DX * R_DX);
    float inv_dx = 1.0f / R_DX;
    float inv_dt = 1.0f / dt;

    for (int32_t z = 0; z < R_NZ; z++) {
        for (int32_t y = 0; y < R_NY; y++) {
            for (int32_t x = 0; x < R_NX; x++) {
                int32_t id = r_idx(x, y, z);

                // Fixed water-table Dirichlet boundary psi = 0 at z = 0
                if (z == 0) {
                    g.adiag[id] = 1.0f;
                    g.axp[id] = 0.0f;
                    g.ayp[id] = 0.0f;
                    g.azp[id] = 0.0f;
                    g.rhs[id] = -g.psi[id];
                    continue;
                }

                float kc = g.cond_k[id];
                float psic = g.psi[id];
                float diag = (g.cap_c[id] + l_stab) * inv_dt;
                float res = -(g.theta_k[id] - g.theta_n[id]) * inv_dt - g.root_sink[id];

                float axp = 0.0f, ayp = 0.0f, azp = 0.0f;

                if (x > 0) {
                    float kx = harmonic_k(kc, g.cond_k[r_idx(x - 1, y, z)]) * inv_dx2;
                    diag += kx;
                    res += kx * (g.psi[r_idx(x - 1, y, z)] - psic);
                }
                if (x + 1 < R_NX) {
                    float kx = harmonic_k(kc, g.cond_k[r_idx(x + 1, y, z)]) * inv_dx2;
                    diag += kx;
                    axp = -kx;
                    res += kx * (g.psi[r_idx(x + 1, y, z)] - psic);
                }
                if (y > 0) {
                    float ky = harmonic_k(kc, g.cond_k[r_idx(x, y - 1, z)]) * inv_dx2;
                    diag += ky;
                    res += ky * (g.psi[r_idx(x, y - 1, z)] - psic);
                }
                if (y + 1 < R_NY) {
                    float ky = harmonic_k(kc, g.cond_k[r_idx(x, y + 1, z)]) * inv_dx2;
                    diag += ky;
                    ayp = -ky;
                    res += ky * (g.psi[r_idx(x, y + 1, z)] - psic);
                }
                // Gravity-driven vertical fluxes d/dz[K * (dpsi/dz + 1)]
                {
                    float kz = harmonic_k(kc, g.cond_k[r_idx(x, y, z - 1)]);
                    float kz_dx2 = kz * inv_dx2;
                    diag += kz_dx2;
                    res += kz_dx2 * (g.psi[r_idx(x, y, z - 1)] - psic) - kz * inv_dx;
                }
                if (z + 1 < R_NZ) {
                    float kz = harmonic_k(kc, g.cond_k[r_idx(x, y, z + 1)]);
                    float kz_dx2 = kz * inv_dx2;
                    diag += kz_dx2;
                    azp = -kz_dx2;
                    res += kz_dx2 * (g.psi[r_idx(x, y, z + 1)] - psic) + kz * inv_dx;
                } else {
                    // Top surface rainfall infiltration Neumann boundary flux
                    res += flux_top * inv_dx;
                }

                g.adiag[id] = diag;
                g.axp[id] = axp;
                g.ayp[id] = ayp;
                g.azp[id] = azp;
                g.rhs[id] = res;
            }
        }
    }
}

void soil_step_infiltration(SoilGrid &g, float dt, float flux_top) {
    for (int32_t i = 0; i < R_TOTAL; i++) {
        g.psi_prev[i] = g.psi[i];
        g.theta_n[i] = g.theta_k[i];
    }

    int32_t substeps = 1;
    float cur_dt = dt;
    float l_stab = 0.015f;

    for (int32_t sub = 0; sub < substeps; sub++) {
        for (int32_t pic = 0; pic < 6; pic++) {
            soil_update_constitutive(g);
            assemble_picard_system(g, cur_dt, flux_top, l_stab);
            solve_linear_pcg(g, 28);
            g.total_picard_iters++;

            float max_dp = 0.0f;
            float min_psi = 0.0f;
            for (int32_t i = 0; i < R_TOTAL; i++) {
                float dp = fabsf(g.dpsi[i]);
                if (dp > max_dp) max_dp = dp;
                g.psi[i] += g.dpsi[i];
                if (g.psi[i] > 0.25f) g.psi[i] = 0.25f;
                if (g.psi[i] < min_psi) min_psi = g.psi[i];
            }

            // Wasm 3.0 exception guard for wetting-front shock divergence
            int32_t status = richards_guard_picard(max_dp, min_psi);
            if (status == 1 && substeps == 1) {
                for (int32_t i = 0; i < R_TOTAL; i++) {
                    g.psi[i] = g.psi_prev[i];
                }
                substeps = 2;
                cur_dt = 0.5f * dt;
                sub = -1;
                g.cutbacks++;
                break;
            } else if (status == 2) {
                for (int32_t i = 0; i < R_TOTAL; i++) {
                    if (g.psi[i] < -25.0f) g.psi[i] = -25.0f;
                }
            }
            if (max_dp < 2e-4f) break;
        }
    }

    soil_update_constitutive(g);
    g.cumulative_infil += flux_top * dt;
}
