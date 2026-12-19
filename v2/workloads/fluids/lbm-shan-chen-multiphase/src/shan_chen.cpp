#include "shan_chen.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

namespace shanchen {

static constexpr int CX[Q] = {0, 1, 0, -1, 0, 1, -1, -1, 1};
static constexpr int CY[Q] = {0, 0, 1, 0, -1, 1, 1, -1, -1};
static constexpr int OPP[Q] = {0, 3, 4, 1, 2, 7, 8, 5, 6};
static constexpr float W[Q] = {
    4.0f / 9.0f,
    1.0f / 9.0f, 1.0f / 9.0f, 1.0f / 9.0f, 1.0f / 9.0f,
    1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f
};

static constexpr float RHO0 = 1.0f;
static constexpr float G_INTER = -5.4f;
static constexpr float TAU = 0.90f;
static constexpr float OMEGA = 1.0f / TAU;
static constexpr float BUOYANCY_G = 0.00018f;
static constexpr float RHO_AVG_REF = 0.72f;

static inline float eos_psi(float rho) {
    float r = rho > 0.01f ? rho : 0.01f;
    return RHO0 * (1.0f - expf(-r / RHO0));
}

bool ShanChenLBM::init() {
    f_ = static_cast<float*>(glorp_malloc(sizeof(float) * Q * NCELLS));
    f_next_ = static_cast<float*>(glorp_malloc(sizeof(float) * Q * NCELLS));
    rho_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    psi_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    ux_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    uy_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    fx_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    fy_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    wall_psi_ = static_cast<float*>(glorp_malloc(sizeof(float) * NCELLS));
    solid_ = static_cast<uint8_t*>(glorp_malloc(sizeof(uint8_t) * NCELLS));

    if (!f_ || !f_next_ || !rho_ || !psi_ || !ux_ || !uy_ || !fx_ || !fy_ || !wall_psi_ || !solid_) {
        return false;
    }

    memset(solid_, 0, NCELLS);
    memset(wall_psi_, 0, sizeof(float) * NCELLS);

    // Top and bottom solid walls with heterogeneous capillary wetting & nucleation sites
    for (int x = 0; x < NX; ++x) {
        solid_[x] = 1; // y = 0 heated bottom wall
        // Hydrophilic surface with 3 hydrophobic micro-cavities for boiling nucleation
        bool cavity = (x >= 13 && x <= 16) || (x >= 31 && x <= 34) || (x >= 47 && x <= 50);
        wall_psi_[x] = cavity ? 0.10f : 0.62f;

        int top = (NY - 1) * NX + x;
        solid_[top] = 1; // y = NY - 1 condensing top wall
        wall_psi_[top] = 0.55f;
    }

    // Two vertical capillary pillars on bottom wall to test wetting meniscus
    for (int y = 1; y <= 6; ++y) {
        solid_[y * NX + 22] = 1;
        wall_psi_[y * NX + 22] = 0.68f;
        solid_[y * NX + 41] = 1;
        wall_psi_[y * NX + 41] = 0.68f;
    }

    uint64_t rng = 0x534348454E323032ULL;
    for (int y = 0; y < NY; ++y) {
        for (int x = 0; x < NX; ++x) {
            int idx = y * NX + x;
            float rho_init = 0.0f;
            if (solid_[idx]) {
                rho_init = 1.0f;
                psi_[idx] = wall_psi_[idx];
            } else {
                // Liquid pool in lower region (y < 20) with seeded vapor nuclei + saturated vapor above
                uint64_t r = glorp_splitmix64(&rng);
                float jitter = (static_cast<float>(r & 0xFFFFu) / 65535.0f - 0.5f) * 0.04f;
                if (y < 20) {
                    rho_init = 1.85f + jitter;
                    // Seed incipient vapor bubbles above nucleation cavities
                    int dx1 = x - 14, dy1 = y - 3;
                    int dx2 = x - 32, dy2 = y - 4;
                    int dx3 = x - 48, dy3 = y - 3;
                    if (dx1 * dx1 + dy1 * dy1 <= 9 || dx2 * dx2 + dy2 * dy2 <= 9 || dx3 * dx3 + dy3 * dy3 <= 9) {
                        rho_init = 0.28f;
                    }
                } else if (y < 24) {
                    // Diffuse liquid-vapor transition interface
                    float frac = static_cast<float>(y - 20) / 4.0f;
                    rho_init = 1.85f * (1.0f - frac) + 0.18f * frac + jitter;
                } else {
                    rho_init = 0.22f + jitter;
                    // Seed two condensing droplets in upper vapor region
                    int dxa = x - 20, dya = y - 34;
                    int dxb = x - 44, dyb = y - 32;
                    if (dxa * dxa + dya * dya <= 12 || dxb * dxb + dyb * dyb <= 10) {
                        rho_init = 1.95f;
                    }
                }
                psi_[idx] = eos_psi(rho_init);
            }
            rho_[idx] = rho_init;
            ux_[idx] = 0.0f;
            uy_[idx] = 0.0f;
            fx_[idx] = 0.0f;
            fy_[idx] = 0.0f;

            for (int q = 0; q < Q; ++q) {
                f_[q * NCELLS + idx] = W[q] * rho_init;
                f_next_[q * NCELLS + idx] = W[q] * rho_init;
            }
        }
    }

    return true;
}

void ShanChenLBM::compute_macroscopic_and_psi() {
    const v128_t zero = wasm_f32x4_splat(0.0f);
    const v128_t min_rho_v = wasm_f32x4_splat(0.05f);

    for (int idx = 0; idx < NCELLS; idx += 4) {
        v128_t f0 = wasm_v128_load(&f_[0 * NCELLS + idx]);
        v128_t f1 = wasm_v128_load(&f_[1 * NCELLS + idx]);
        v128_t f2 = wasm_v128_load(&f_[2 * NCELLS + idx]);
        v128_t f3 = wasm_v128_load(&f_[3 * NCELLS + idx]);
        v128_t f4 = wasm_v128_load(&f_[4 * NCELLS + idx]);
        v128_t f5 = wasm_v128_load(&f_[5 * NCELLS + idx]);
        v128_t f6 = wasm_v128_load(&f_[6 * NCELLS + idx]);
        v128_t f7 = wasm_v128_load(&f_[7 * NCELLS + idx]);
        v128_t f8 = wasm_v128_load(&f_[8 * NCELLS + idx]);

        v128_t rho = wasm_f32x4_add(
            wasm_f32x4_add(wasm_f32x4_add(f0, f1), wasm_f32x4_add(f2, f3)),
            wasm_f32x4_add(wasm_f32x4_add(f4, f5), wasm_f32x4_add(f6, wasm_f32x4_add(f7, f8)))
        );
        rho = wasm_f32x4_max(rho, min_rho_v);

        v128_t px = wasm_f32x4_sub(
            wasm_f32x4_add(f1, wasm_f32x4_add(f5, f8)),
            wasm_f32x4_add(f3, wasm_f32x4_add(f6, f7))
        );
        v128_t py = wasm_f32x4_sub(
            wasm_f32x4_add(f2, wasm_f32x4_add(f5, f6)),
            wasm_f32x4_add(f4, wasm_f32x4_add(f7, f8))
        );

        v128_t inv_rho = wasm_f32x4_div(wasm_f32x4_splat(1.0f), rho);
        v128_t vx = wasm_f32x4_mul(px, inv_rho);
        v128_t vy = wasm_f32x4_mul(py, inv_rho);

        wasm_v128_store(&rho_[idx], rho);
        wasm_v128_store(&ux_[idx], vx);
        wasm_v128_store(&uy_[idx], vy);
    }

    for (int idx = 0; idx < NCELLS; ++idx) {
        if (solid_[idx]) {
            psi_[idx] = wall_psi_[idx];
            ux_[idx] = 0.0f;
            uy_[idx] = 0.0f;
        } else {
            psi_[idx] = eos_psi(rho_[idx]);
        }
    }
    (void)zero;
}

void ShanChenLBM::compute_interaction_forces() {
    const v128_t g_v = wasm_f32x4_splat(-G_INTER);
    const v128_t buoy_v = wasm_f32x4_splat(BUOYANCY_G);
    const v128_t rho_ref_v = wasm_f32x4_splat(RHO_AVG_REF);
    const v128_t w_card = wasm_f32x4_splat(1.0f / 9.0f);
    const v128_t w_diag = wasm_f32x4_splat(1.0f / 36.0f);

    for (int y = 1; y < NY - 1; ++y) {
        const float* row_m = &psi_[(y - 1) * NX];
        const float* row_0 = &psi_[y * NX];
        const float* row_p = &psi_[(y + 1) * NX];

        for (int x = 0; x < NX; x += 4) {
            int idx = y * NX + x;
            v128_t psi_c = wasm_v128_load(&row_0[x]);
            v128_t rho_c = wasm_v128_load(&rho_[idx]);

            // Periodic horizontal neighbors using scalar gather for boundary lanes, direct SIMD for interior
            float n_e[4], n_w[4], n_ne[4], n_nw[4], n_se[4], n_sw[4];
            for (int k = 0; k < 4; ++k) {
                int xk = x + k;
                int xp = (xk + 1) & (NX - 1);
                int xm = (xk - 1) & (NX - 1);
                n_e[k] = row_0[xp];
                n_w[k] = row_0[xm];
                n_ne[k] = row_p[xp];
                n_nw[k] = row_p[xm];
                n_se[k] = row_m[xp];
                n_sw[k] = row_m[xm];
            }
            v128_t p_e = wasm_v128_load(n_e);
            v128_t p_w = wasm_v128_load(n_w);
            v128_t p_n = wasm_v128_load(&row_p[x]);
            v128_t p_s = wasm_v128_load(&row_m[x]);
            v128_t p_ne = wasm_v128_load(n_ne);
            v128_t p_nw = wasm_v128_load(n_nw);
            v128_t p_se = wasm_v128_load(n_se);
            v128_t p_sw = wasm_v128_load(n_sw);

            v128_t sum_x = wasm_f32x4_add(
                wasm_f32x4_mul(w_card, wasm_f32x4_sub(p_e, p_w)),
                wasm_f32x4_mul(w_diag, wasm_f32x4_sub(wasm_f32x4_add(p_ne, p_se), wasm_f32x4_add(p_nw, p_sw)))
            );
            v128_t sum_y = wasm_f32x4_add(
                wasm_f32x4_mul(w_card, wasm_f32x4_sub(p_n, p_s)),
                wasm_f32x4_mul(w_diag, wasm_f32x4_sub(wasm_f32x4_add(p_ne, p_nw), wasm_f32x4_add(p_se, p_sw)))
            );

            v128_t fx = wasm_f32x4_mul(g_v, wasm_f32x4_mul(psi_c, sum_x));
            v128_t fy_inter = wasm_f32x4_mul(g_v, wasm_f32x4_mul(psi_c, sum_y));
            // Thermal/gravitational buoyancy: lighter vapor rises, denser liquid settles
            v128_t fy_buoy = wasm_f32x4_mul(buoy_v, wasm_f32x4_sub(rho_ref_v, rho_c));
            v128_t fy = wasm_f32x4_add(fy_inter, fy_buoy);

            wasm_v128_store(&fx_[idx], fx);
            wasm_v128_store(&fy_[idx], fy);
        }
    }
}

void ShanChenLBM::collide_and_stream() {
    const v128_t omega_v = wasm_f32x4_splat(OMEGA);
    const v128_t one_minus_omega_v = wasm_f32x4_splat(1.0f - OMEGA);
    const v128_t tau_v = wasm_f32x4_splat(TAU);
    const v128_t c1_5 = wasm_f32x4_splat(1.5f);
    const v128_t c3 = wasm_f32x4_splat(3.0f);
    const v128_t c4_5 = wasm_f32x4_splat(4.5f);
    const v128_t max_u = wasm_f32x4_splat(0.22f);
    const v128_t min_u = wasm_f32x4_splat(-0.22f);

    // Collide in-place in f_ using SIMD128 Shan-Chen velocity shift u_eq = u + tau * F / rho
    for (int y = 1; y < NY - 1; ++y) {
        for (int x = 0; x < NX; x += 4) {
            int idx = y * NX + x;
            v128_t rho = wasm_v128_load(&rho_[idx]);
            v128_t inv_rho = wasm_f32x4_div(wasm_f32x4_splat(1.0f), rho);
            v128_t vx = wasm_f32x4_add(wasm_v128_load(&ux_[idx]),
                                       wasm_f32x4_mul(tau_v, wasm_f32x4_mul(wasm_v128_load(&fx_[idx]), inv_rho)));
            v128_t vy = wasm_f32x4_add(wasm_v128_load(&uy_[idx]),
                                       wasm_f32x4_mul(tau_v, wasm_f32x4_mul(wasm_v128_load(&fy_[idx]), inv_rho)));

            vx = wasm_f32x4_max(min_u, wasm_f32x4_min(max_u, vx));
            vy = wasm_f32x4_max(min_u, wasm_f32x4_min(max_u, vy));

            v128_t u2 = wasm_f32x4_mul(c1_5, wasm_f32x4_add(wasm_f32x4_mul(vx, vx), wasm_f32x4_mul(vy, vy)));

            for (int q = 0; q < Q; ++q) {
                v128_t w_v = wasm_f32x4_splat(W[q]);
                v128_t cx_v = wasm_f32x4_splat(static_cast<float>(CX[q]));
                v128_t cy_v = wasm_f32x4_splat(static_cast<float>(CY[q]));
                v128_t cu = wasm_f32x4_add(wasm_f32x4_mul(cx_v, vx), wasm_f32x4_mul(cy_v, vy));
                v128_t feq = wasm_f32x4_mul(
                    wasm_f32x4_mul(w_v, rho),
                    wasm_f32x4_sub(
                        wasm_f32x4_add(wasm_f32x4_splat(1.0f), wasm_f32x4_mul(c3, cu)),
                        wasm_f32x4_sub(u2, wasm_f32x4_mul(c4_5, wasm_f32x4_mul(cu, cu)))
                    )
                );
                v128_t fq = wasm_v128_load(&f_[q * NCELLS + idx]);
                v128_t f_post = wasm_f32x4_add(wasm_f32x4_mul(one_minus_omega_v, fq), wasm_f32x4_mul(omega_v, feq));
                wasm_v128_store(&f_[q * NCELLS + idx], f_post);
            }
        }
    }

    // Stream with bounce-back on solid obstacles/walls
    for (int y = 0; y < NY; ++y) {
        for (int x = 0; x < NX; ++x) {
            int idx = y * NX + x;
            if (solid_[idx]) continue;

            for (int q = 0; q < Q; ++q) {
                int nx = (x + CX[q]) & (NX - 1);
                int ny = y + CY[q];
                if (ny < 0 || ny >= NY) {
                    f_next_[OPP[q] * NCELLS + idx] = f_[q * NCELLS + idx];
                    continue;
                }
                int nidx = ny * NX + nx;
                if (solid_[nidx]) {
                    f_next_[OPP[q] * NCELLS + idx] = f_[q * NCELLS + idx];
                } else {
                    f_next_[q * NCELLS + nidx] = f_[q * NCELLS + idx];
                }
            }
        }
    }

    float* tmp = f_;
    f_ = f_next_;
    f_next_ = tmp;
}

void ShanChenLBM::step(int num_steps) {
    for (int s = 0; s < num_steps; ++s) {
        compute_macroscopic_and_psi();
        compute_interaction_forces();
        collide_and_stream();
    }
    compute_macroscopic_and_psi();
}

SimStats ShanChenLBM::compute_stats() const {
    SimStats st{};
    st.min_rho = 1e9f;
    st.max_rho = -1e9f;
    uint64_t h = glorp_fnv1a64_init();

    const v128_t scale = wasm_f32x4_splat(4096.0f);
    const v128_t vscale = wasm_f32x4_splat(65536.0f);

    for (int y = 1; y < NY - 1; ++y) {
        for (int x = 0; x < NX; x += 4) {
            int idx = y * NX + x;
            v128_t r_v = wasm_v128_load(&rho_[idx]);
            v128_t ux_v = wasm_v128_load(&ux_[idx]);
            v128_t uy_v = wasm_v128_load(&uy_[idx]);

            // Saturating float-to-int quantization of density and velocity lanes
            v128_t qr = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(r_v, scale));
            v128_t qux = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(ux_v, vscale));
            v128_t quy = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(uy_v, vscale));

            int32_t r_lanes[4], ux_lanes[4], uy_lanes[4];
            wasm_v128_store(r_lanes, qr);
            wasm_v128_store(ux_lanes, qux);
            wasm_v128_store(uy_lanes, quy);

            for (int k = 0; k < 4; ++k) {
                int c = idx + k;
                if (solid_[c]) continue;
                float r = rho_[c];
                st.total_mass += r;
                if (r < st.min_rho) st.min_rho = r;
                if (r > st.max_rho) st.max_rho = r;
                st.kinetic_energy += 0.5f * r * (ux_[c] * ux_[c] + uy_[c] * uy_[c]);
                if (r > 1.2f) st.liquid_cells++;
                else if (r < 0.5f) st.vapor_cells++;

                uint64_t packed = (static_cast<uint64_t>(static_cast<uint32_t>(r_lanes[k])) << 32) ^
                                  (static_cast<uint64_t>(static_cast<uint32_t>(ux_lanes[k])) << 16) ^
                                  static_cast<uint64_t>(static_cast<uint32_t>(uy_lanes[k]));
                h = glorp_fnv1a64_u64(h, packed);
            }
        }
    }

    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.liquid_cells));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.vapor_cells));
    st.field_hash = h;
    return st;
}

} // namespace shanchen
