#include "upres_types.hpp"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include <wasm_simd128.h>

namespace upres {

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline float minf(float a, float b) {
    return a < b ? a : b;
}

void FineGrid::allocate() {
    dens = static_cast<float*>(glorp_calloc(FCELLS, sizeof(float)));
    dens_tmp = static_cast<float*>(glorp_calloc(FCELLS, sizeof(float)));
    turb_u = static_cast<float*>(glorp_calloc(FCELLS, sizeof(float)));
    turb_v = static_cast<float*>(glorp_calloc(FCELLS, sizeof(float)));
    turb_w = static_cast<float*>(glorp_calloc(FCELLS, sizeof(float)));
    active_mask = static_cast<uint8_t*>(glorp_calloc(FCELLS, sizeof(uint8_t)));
}

static inline float sample_trilinear_coarse(const float* f, float x, float y, float z) {
    x = clampf(x, 0.0f, static_cast<float>(CNX) - 1.001f);
    y = clampf(y, 0.0f, static_cast<float>(CNY) - 1.001f);
    z = clampf(z, 0.0f, static_cast<float>(CNZ) - 1.001f);
    int x0 = static_cast<int>(x);
    int y0 = static_cast<int>(y);
    int z0 = static_cast<int>(z);
    float sx = x - x0, sy = y - y0, sz = z - z0;
    int x1 = x0 + 1, y1 = y0 + 1, z1 = z0 + 1;
    float c00 = f[cidx(x0, y0, z0)] + sx * (f[cidx(x1, y0, z0)] - f[cidx(x0, y0, z0)]);
    float c10 = f[cidx(x0, y1, z0)] + sx * (f[cidx(x1, y1, z0)] - f[cidx(x0, y1, z0)]);
    float c01 = f[cidx(x0, y0, z1)] + sx * (f[cidx(x1, y0, z1)] - f[cidx(x0, y0, z1)]);
    float c11 = f[cidx(x0, y1, z1)] + sx * (f[cidx(x1, y1, z1)] - f[cidx(x0, y1, z1)]);
    float c0 = c00 + sy * (c10 - c00);
    float c1 = c01 + sy * (c11 - c01);
    return c0 + sz * (c1 - c0);
}

void FineGrid::init_from_coarse(const CoarseGrid& cg) {
    for (int z = 0; z < FNZ; z++) {
        float cz = z * 0.5f;
        for (int y = 0; y < FNY; y++) {
            float cy = y * 0.5f;
            for (int x = 0; x < FNX; x++) {
                float cx = x * 0.5f;
                dens[fidx(x, y, z)] = sample_trilinear_coarse(cg.dens, cx, cy, cz);
            }
        }
    }
}

// Separable 3-tap quadratic B-spline wavelet low-pass filter [0.25, 0.5, 0.25]
// followed by high-pass residual hp = orig - lp and relaxed-SIMD band energy.
static void wavelet_bandpass_3d(CoarseGrid& cg) {
    float* tmp_x = cg.u_tmp;
    float* tmp_y = cg.v_tmp;

    auto filter_axis = [&](const float* src, float* dst_lp, float* dst_hp) {
        // X pass -> tmp_x
        for (int z = 0; z < CNZ; z++) {
            for (int y = 0; y < CNY; y++) {
                for (int x = 0; x < CNX; x++) {
                    int xm = (x > 0) ? x - 1 : 0;
                    int xp = (x + 1 < CNX) ? x + 1 : CNX - 1;
                    tmp_x[cidx(x, y, z)] = 0.25f * src[cidx(xm, y, z)] +
                                           0.50f * src[cidx(x, y, z)] +
                                           0.25f * src[cidx(xp, y, z)];
                }
            }
        }
        // Y pass -> tmp_y
        for (int z = 0; z < CNZ; z++) {
            for (int y = 0; y < CNY; y++) {
                int ym = (y > 0) ? y - 1 : 0;
                int yp = (y + 1 < CNY) ? y + 1 : CNY - 1;
                for (int x = 0; x < CNX; x++) {
                    tmp_y[cidx(x, y, z)] = 0.25f * tmp_x[cidx(x, ym, z)] +
                                           0.50f * tmp_x[cidx(x, y, z)] +
                                           0.25f * tmp_x[cidx(x, yp, z)];
                }
            }
        }
        // Z pass -> dst_lp, and compute hp = src - dst_lp with relaxed-SIMD
        const v128_t w_edge = wasm_f32x4_splat(0.25f);
        const v128_t w_mid  = wasm_f32x4_splat(0.50f);
        for (int z = 0; z < CNZ; z++) {
            int zm = (z > 0) ? z - 1 : 0;
            int zp = (z + 1 < CNZ) ? z + 1 : CNZ - 1;
            for (int y = 0; y < CNY; y++) {
                int base = cidx(0, y, z);
                int base_m = cidx(0, y, zm);
                int base_p = cidx(0, y, zp);
                for (int x = 0; x < CNX; x += 4) {
                    v128_t vm = wasm_v128_load(tmp_y + base_m + x);
                    v128_t vc = wasm_v128_load(tmp_y + base + x);
                    v128_t vp = wasm_v128_load(tmp_y + base_p + x);
                    v128_t lp = wasm_f32x4_relaxed_madd(
                        w_edge, wasm_f32x4_add(vm, vp),
                        wasm_f32x4_mul(w_mid, vc)
                    );
                    wasm_v128_store(dst_lp + base + x, lp);
                    v128_t orig = wasm_v128_load(src + base + x);
                    wasm_v128_store(dst_hp + base + x, wasm_f32x4_sub(orig, lp));
                }
            }
        }
    };

    filter_axis(cg.u, cg.lp_u, cg.hp_u);
    filter_axis(cg.v, cg.lp_v, cg.hp_v);
    filter_axis(cg.w, cg.lp_w, cg.hp_w);

    // Band-pass kinetic energy: E = 0.5 * (hp_u^2 + hp_v^2 + hp_w^2) via relaxed_madd
    const v128_t half = wasm_f32x4_splat(0.5f);
    const v128_t min_e = wasm_f32x4_splat(0.0f);
    const v128_t max_e = wasm_f32x4_splat(8.0f);
    for (int i = 0; i < CCELLS; i += 4) {
        v128_t hu = wasm_v128_load(cg.hp_u + i);
        v128_t hv = wasm_v128_load(cg.hp_v + i);
        v128_t hw = wasm_v128_load(cg.hp_w + i);
        v128_t sq = wasm_f32x4_relaxed_madd(
            hw, hw,
            wasm_f32x4_relaxed_madd(hv, hv, wasm_f32x4_mul(hu, hu))
        );
        v128_t e = wasm_f32x4_mul(half, sq);
        e = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(e, min_e), max_e);
        wasm_v128_store(cg.band_energy + i, e);
    }
}

void FineGrid::compute_wavelet_and_curl(CoarseGrid& cg, float time_t) {
    wavelet_bandpass_3d(cg);

    // Branch-hinted active-region classification in Wasm 3.0 WAT helper
    // Marks fine cells where upsampled density or band energy exceeds threshold
    upres_branch_filter_band(cg.band_energy, dens, active_mask, FCELLS, 0.008f);

    const float eps = 0.04f;
    const float inv2eps = 0.5f / eps;
    const float freq0 = 0.24f;
    const float freq1 = 0.49f;

    // Synthesize divergence-free Bridson curl-noise on active fine cells using stb_perlin
    for (int z = 1; z < FNZ - 1; z++) {
        float fz = static_cast<float>(z);
        float cz = fz * 0.5f;
        for (int y = 1; y < FNY - 1; y++) {
            float fy = static_cast<float>(y);
            float cy = fy * 0.5f;
            for (int x = 1; x < FNX - 1; x++) {
                int id = fidx(x, y, z);
                float fx = static_cast<float>(x);
                float cx = fx * 0.5f;

                float band_e = sample_trilinear_coarse(cg.band_energy, cx, cy, cz);
                float dval = dens[id];
                if (!active_mask[id] && band_e < 0.0025f && dval < 0.02f) {
                    turb_u[id] = 0.0f;
                    turb_v[id] = 0.0f;
                    turb_w[id] = 0.0f;
                    continue;
                }

                // Kolmogorov-style amplitude modulation: sqrt(band_energy)
                float amp = 1.65f * sqrtf(band_e + 0.001f);
                // Distance ramp near solid domain walls so normal velocity vanishes
                float wall_d = minf(minf(fx, static_cast<float>(FNX - 1) - fx),
                                    minf(fy, minf(static_cast<float>(FNZ - 1) - fz, fz)));
                float ramp = clampf(wall_d * 0.35f, 0.0f, 1.0f);
                amp *= ramp;

                // 2-octave curl of 3D vector potential psi = (psi_x, psi_y, psi_z)
                auto pot = [&](float px, float py, float pz, int comp) -> float {
                    float ox = comp * 31.7f + time_t * 0.65f;
                    float oy = comp * 17.3f - time_t * 0.41f;
                    float oz = comp * 53.1f + time_t * 0.29f;
                    float n0 = stb_perlin_noise3(px * freq0 + ox, py * freq0 + oy, pz * freq0 + oz, 0, 0, 0);
                    float n1 = stb_perlin_noise3(px * freq1 + ox * 1.3f, py * freq1 + oy, pz * freq1 + oz, 0, 0, 0);
                    return n0 + 0.5f * n1;
                };

                float dpsi_z_dy = (pot(fx, fy + eps, fz, 2) - pot(fx, fy - eps, fz, 2)) * inv2eps;
                float dpsi_y_dz = (pot(fx, fy, fz + eps, 1) - pot(fx, fy, fz - eps, 1)) * inv2eps;
                float dpsi_x_dz = (pot(fx, fy, fz + eps, 0) - pot(fx, fy, fz - eps, 0)) * inv2eps;
                float dpsi_z_dx = (pot(fx + eps, fy, fz, 2) - pot(fx - eps, fy, fz, 2)) * inv2eps;
                float dpsi_y_dx = (pot(fx + eps, fy, fz, 1) - pot(fx - eps, fy, fz, 1)) * inv2eps;
                float dpsi_x_dy = (pot(fx, fy + eps, fz, 0) - pot(fx, fy - eps, fz, 0)) * inv2eps;

                turb_u[id] = amp * (dpsi_z_dy - dpsi_y_dz);
                turb_v[id] = amp * (dpsi_x_dz - dpsi_z_dx);
                turb_w[id] = amp * (dpsi_y_dx - dpsi_x_dy);
            }
        }
    }
}

static inline float sample_trilinear_fine(const float* f, float x, float y, float z) {
    x = clampf(x, 0.5f, static_cast<float>(FNX) - 1.501f);
    y = clampf(y, 0.5f, static_cast<float>(FNY) - 1.501f);
    z = clampf(z, 0.5f, static_cast<float>(FNZ) - 1.501f);
    int x0 = static_cast<int>(x);
    int y0 = static_cast<int>(y);
    int z0 = static_cast<int>(z);
    float sx = x - x0, sy = y - y0, sz = z - z0;
    int x1 = x0 + 1, y1 = y0 + 1, z1 = z0 + 1;
    float c00 = f[fidx(x0, y0, z0)] + sx * (f[fidx(x1, y0, z0)] - f[fidx(x0, y0, z0)]);
    float c10 = f[fidx(x0, y1, z0)] + sx * (f[fidx(x1, y1, z0)] - f[fidx(x0, y1, z0)]);
    float c01 = f[fidx(x0, y0, z1)] + sx * (f[fidx(x1, y0, z1)] - f[fidx(x0, y0, z1)]);
    float c11 = f[fidx(x0, y1, z1)] + sx * (f[fidx(x1, y1, z1)] - f[fidx(x0, y1, z1)]);
    float c0 = c00 + sy * (c10 - c00);
    float c1 = c01 + sy * (c11 - c01);
    return c0 + sz * (c1 - c0);
}

void FineGrid::advect_fine_density(const CoarseGrid& cg, float dt) {
    const float sub_dt = dt * 2.0f; // 2x finer grid spacing
    for (int z = 1; z < FNZ - 1; z++) {
        float cz = z * 0.5f;
        for (int y = 1; y < FNY - 1; y++) {
            float cy = y * 0.5f;
            for (int x = 1; x < FNX - 1; x++) {
                int id = fidx(x, y, z);
                float cx = x * 0.5f;
                float cu = sample_trilinear_coarse(cg.u, cx, cy, cz);
                float cv = sample_trilinear_coarse(cg.v, cx, cy, cz);
                float cw = sample_trilinear_coarse(cg.w, cx, cy, cz);

                float vx = cu + turb_u[id];
                float vy = cv + turb_v[id];
                float vz = cw + turb_w[id];

                // RK2 midpoint backtrace on fine smoke field
                float mx = static_cast<float>(x) - 0.5f * sub_dt * vx;
                float my = static_cast<float>(y) - 0.5f * sub_dt * vy;
                float mz = static_cast<float>(z) - 0.5f * sub_dt * vz;

                float vx2 = sample_trilinear_coarse(cg.u, mx * 0.5f, my * 0.5f, mz * 0.5f) +
                            sample_trilinear_fine(turb_u, mx, my, mz);
                float vy2 = sample_trilinear_coarse(cg.v, mx * 0.5f, my * 0.5f, mz * 0.5f) +
                            sample_trilinear_fine(turb_v, mx, my, mz);
                float vz2 = sample_trilinear_coarse(cg.w, mx * 0.5f, my * 0.5f, mz * 0.5f) +
                            sample_trilinear_fine(turb_w, mx, my, mz);

                float bx = static_cast<float>(x) - sub_dt * vx2;
                float by = static_cast<float>(y) - sub_dt * vy2;
                float bz = static_cast<float>(z) - sub_dt * vz2;

                float d_adv = sample_trilinear_fine(dens, bx, by, bz);
                float d_coarse = sample_trilinear_coarse(cg.dens, cx, cy, cz);
                // Blend coarse source replenishment in lower jet region
                float blend = (y <= 6) ? 0.25f : 0.04f;
                dens_tmp[id] = clampf((1.0f - blend) * d_adv + blend * d_coarse, 0.0f, 3.0f);
            }
        }
    }
    memcpy(dens, dens_tmp, sizeof(float) * FCELLS);
}

} // namespace upres
