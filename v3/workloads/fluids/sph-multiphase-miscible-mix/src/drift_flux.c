#include "multiphase_types.h"
#include <wasm_simd128.h>

static const float kPhaseRho[MP_NPHASES]  = { 1000.0f, 780.0f, 1080.0f };
static const float kPhaseVisc[MP_NPHASES] = { 0.015f, 0.045f, 0.022f };
static const float kPhaseDiff[MP_NPHASES] = { 0.002f, 0.0f, 0.018f }; /* oil=immiscible (0), cream=miscible */
static const float kPartVol = 0.0014f;

static inline int32_t clamp_cell(int32_t c) {
    return c < 0 ? 0 : (c >= MP_HASH_N ? MP_HASH_N - 1 : c);
}

static inline int32_t hash_cell(int32_t cx, int32_t cy, int32_t cz) {
    return (cz * MP_HASH_N + cy) * MP_HASH_N + cx;
}

static void mp_build_hash(MultiphaseSph *s) {
    for (int32_t c = 0; c < MP_HASH_TOTAL; c++) s->cell_head[c] = -1;
    float inv_h = 1.0f / MP_H;
    for (int32_t i = 0; i < s->count; i++) {
        int32_t cx = clamp_cell((int32_t)(s->px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s->py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s->pz[i] * inv_h));
        int32_t cell = hash_cell(cx, cy, cz);
        s->cell_next[i] = s->cell_head[cell];
        s->cell_head[cell] = i;
    }
}

/* Vectorized relaxed-SIMD Euler integration: p += dt * v */
static void vec_advance_relaxed(float *p, const float *v, float dt, int32_t n) {
    v128_t vdt = wasm_f32x4_splat(dt);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vv = wasm_v128_load(v + i);
        wasm_v128_store(p + i, wasm_f32x4_relaxed_madd(vdt, vv, vp));
    }
    for (; i < n; i++) p[i] += dt * v[i];
}

void mp_step(MultiphaseSph *s, float dt) {
    const int32_t n = s->count;
    const float poly6 = 315.0f / (64.0f * 3.14159265f * powf(MP_H, 9.0f));
    const float spiky_grad = -45.0f / (3.14159265f * powf(MP_H, 6.0f));
    const float inv_h = 1.0f / MP_H;

    mp_build_hash(s);

    /* 1. Compute rest mixture density for all particles first, then SPH density and Tait EOS pressure */
    for (int32_t i = 0; i < n; i++) {
        float rm = 0.0f;
        for (int k = 0; k < MP_NPHASES; k++) {
            rm += s->alpha[i * 3 + k] * kPhaseRho[k];
        }
        s->rho_rest[i] = rm;
    }

    for (int32_t i = 0; i < n; i++) {
        float rm = s->rho_rest[i];

        int32_t cx = clamp_cell((int32_t)(s->px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s->py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s->pz[i] * inv_h));

        float rho_sum = 0.0f;
        for (int32_t oz = -1; oz <= 1; oz++) {
            int32_t nz = cz + oz;
            if (nz < 0 || nz >= MP_HASH_N) continue;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = cy + oy;
                if (ny < 0 || ny >= MP_HASH_N) continue;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = cx + ox;
                    if (nx < 0 || nx >= MP_HASH_N) continue;
                    int32_t j = s->cell_head[hash_cell(nx, ny, nz)];
                    while (j >= 0) {
                        float dx = s->px[i] - s->px[j];
                        float dy = s->py[i] - s->py[j];
                        float dz = s->pz[i] - s->pz[j];
                        float r2 = dx * dx + dy * dy + dz * dz;
                        if (mp_bh_in_kernel(r2, MP_H2)) {
                            float q = MP_H2 - r2;
                            rho_sum += s->rho_rest[j] * kPartVol * poly6 * q * q * q;
                        }
                        j = s->cell_next[j];
                    }
                }
            }
        }
        s->rho[i] = rho_sum > 0.7f * rm ? rho_sum : 0.7f * rm;
        float ratio = s->rho[i] / rm;
        float p_tait = 180.0f * (ratio * ratio * ratio - 1.0f);
        s->press[i] = (p_tait > 0.0f ? p_tait : 0.0f) + 6.0f;
    }

    /* 2. Mixture pressure + viscosity + immiscible interfacial separation forces */
    for (int32_t i = 0; i < n; i++) {
        float fx = 0.0f, fy = -9.81f * s->rho[i], fz = 0.0f;
        float visc_i = s->alpha[i * 3 + 0] * kPhaseVisc[0] +
                       s->alpha[i * 3 + 1] * kPhaseVisc[1] +
                       s->alpha[i * 3 + 2] * kPhaseVisc[2];

        int32_t cx = clamp_cell((int32_t)(s->px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s->py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s->pz[i] * inv_h));

        for (int32_t oz = -1; oz <= 1; oz++) {
            int32_t nz = cz + oz;
            if (nz < 0 || nz >= MP_HASH_N) continue;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = cy + oy;
                if (ny < 0 || ny >= MP_HASH_N) continue;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = cx + ox;
                    if (nx < 0 || nx >= MP_HASH_N) continue;
                    int32_t j = s->cell_head[hash_cell(nx, ny, nz)];
                    while (j >= 0) {
                        if (j != i) {
                            float dx = s->px[i] - s->px[j];
                            float dy = s->py[i] - s->py[j];
                            float dz = s->pz[i] - s->pz[j];
                            float r2 = dx * dx + dy * dy + dz * dz;
                            if (mp_bh_in_kernel(r2, MP_H2) && r2 > 1e-9f) {
                                float r = sqrtf(r2);
                                float inv_r = 1.0f / r;
                                float hr = MP_H - r;
                                float mj = s->rho_rest[j] * kPartVol;
                                float wgrad = spiky_grad * hr * hr;

                                float fp = -mj * (s->press[i] + s->press[j]) / (2.0f * s->rho[j]) * wgrad * inv_r;
                                float visc_j = s->alpha[j * 3 + 0] * kPhaseVisc[0] +
                                               s->alpha[j * 3 + 1] * kPhaseVisc[1] +
                                               s->alpha[j * 3 + 2] * kPhaseVisc[2];
                                float fvisc = 0.5f * (visc_i + visc_j) * mj / s->rho[j] * hr * 18.0f;

                                /* Immiscible oil-water interfacial repulsion */
                                float f_imm = 0.0f;
                                if (mp_bh_is_immiscible_pair(s->alpha[i * 3 + 1], s->alpha[j * 3 + 1])) {
                                    f_imm = 14.0f * mj * (hr / MP_H) * inv_r;
                                    s->immiscible_pairs++;
                                }

                                fx += (fp + f_imm) * dx + fvisc * (s->vx[j] - s->vx[i]);
                                fy += (fp + f_imm) * dy + fvisc * (s->vy[j] - s->vy[i]);
                                fz += (fp + f_imm) * dz + fvisc * (s->vz[j] - s->vz[i]);
                            }
                        }
                        j = s->cell_next[j];
                    }
                }
            }
        }

        float inv_rho = 1.0f / s->rho[i];
        s->ax[i] = fx * inv_rho;
        s->ay[i] = fy * inv_rho;
        s->az[i] = fz * inv_rho;
    }

    /* 3. Algebraic drift-flux slip velocity u_{d,k} via Schiller-Naumann drag law */
    const float d_drop = 0.012f;
    for (int32_t i = 0; i < n; i++) {
        float rm = s->rho_rest[i];
        float eff_gx = -s->ax[i];
        float eff_gy = -9.81f - s->ay[i];
        float eff_gz = -s->az[i];
        float gmag = sqrtf(eff_gx * eff_gx + eff_gy * eff_gy + eff_gz * eff_gz) + 1e-4f;

        for (int k = 0; k < MP_NPHASES; k++) {
            float drho = (kPhaseRho[k] - rm) / rm;
            float slip_est = d_drop * d_drop * fabsf(kPhaseRho[k] - rm) * gmag / (18.0f * kPhaseVisc[0]);
            float re = (rm * slip_est * d_drop) / kPhaseVisc[0] + 1e-3f;
            /* Schiller-Naumann drag factor: 1 + 0.15 * Re^0.687 */
            float f_drag = 1.0f + 0.15f * powf(re, 0.687f);
            float tau_k = (kPhaseRho[k] * d_drop * d_drop) / (18.0f * kPhaseVisc[0] * f_drag);
            float scale = tau_k * drho;
            s->ud_x[i * 3 + k] = scale * eff_gx;
            s->ud_y[i * 3 + k] = scale * eff_gy;
            s->ud_z[i * 3 + k] = scale * eff_gz;
        }
    }

    /* 4. Phase volume fraction transport (drift-flux divergence + Fickian diffusion + sharpening) */
    for (int32_t i = 0; i < n * 3; i++) s->dalpha[i] = 0.0f;

    for (int32_t i = 0; i < n; i++) {
        int32_t cx = clamp_cell((int32_t)(s->px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s->py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s->pz[i] * inv_h));

        for (int32_t oz = -1; oz <= 1; oz++) {
            int32_t nz = cz + oz;
            if (nz < 0 || nz >= MP_HASH_N) continue;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = cy + oy;
                if (ny < 0 || ny >= MP_HASH_N) continue;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = cx + ox;
                    if (nx < 0 || nx >= MP_HASH_N) continue;
                    int32_t j = s->cell_head[hash_cell(nx, ny, nz)];
                    while (j >= 0) {
                        if (j != i) {
                            float dx = s->px[i] - s->px[j];
                            float dy = s->py[i] - s->py[j];
                            float dz = s->pz[i] - s->pz[j];
                            float r2 = dx * dx + dy * dy + dz * dz;
                            if (mp_bh_in_kernel(r2, MP_H2) && r2 > 1e-9f) {
                                float r = sqrtf(r2);
                                float hr = MP_H - r;
                                float vj = kPartVol;
                                float wgrad = spiky_grad * hr * hr / r;

                                for (int k = 0; k < MP_NPHASES; k++) {
                                    float ai = s->alpha[i * 3 + k];
                                    float aj = s->alpha[j * 3 + k];
                                    /* Drift-flux convective flux */
                                    float flux_x = ai * s->ud_x[i * 3 + k] + aj * s->ud_x[j * 3 + k];
                                    float flux_y = ai * s->ud_y[i * 3 + k] + aj * s->ud_y[j * 3 + k];
                                    float flux_z = ai * s->ud_z[i * 3 + k] + aj * s->ud_z[j * 3 + k];
                                    float drift = -(flux_x * dx + flux_y * dy + flux_z * dz) * wgrad * vj;

                                    /* Miscible Brownian diffusion (Phase 0 & 2) vs immiscible sharpening (Phase 1) */
                                    float diff = kPhaseDiff[k] * (aj - ai) * (hr / MP_H) * 14.0f * vj;
                                    if (k == 1) {
                                        /* Anti-diffusive interface compression for immiscible oil */
                                        diff = -0.025f * ai * (1.0f - ai) * (aj - ai) * (hr / MP_H) * vj;
                                    }
                                    s->dalpha[i * 3 + k] += drift + diff;
                                }
                            }
                        }
                        j = s->cell_next[j];
                    }
                }
            }
        }
    }

    for (int32_t i = 0; i < n; i++) {
        float a0 = s->alpha[i * 3 + 0] + dt * s->dalpha[i * 3 + 0];
        float a1 = s->alpha[i * 3 + 1] + dt * s->dalpha[i * 3 + 1];
        float a2 = s->alpha[i * 3 + 2] + dt * s->dalpha[i * 3 + 2];
        if (mp_bh_needs_simplex_clamp(a0, a1, a2)) {
            if (a0 < 0.0f) a0 = 0.0f;
            if (a1 < 0.0f) a1 = 0.0f;
            if (a2 < 0.0f) a2 = 0.0f;
            s->simplex_clamps++;
        }
        float sum = a0 + a1 + a2;
        if (sum > 1e-6f) {
            float inv_s = 1.0f / sum;
            s->alpha[i * 3 + 0] = a0 * inv_s;
            s->alpha[i * 3 + 1] = a1 * inv_s;
            s->alpha[i * 3 + 2] = a2 * inv_s;
        }
    }

    /* 5. Advance velocities and positions with relaxed-SIMD */
    vec_advance_relaxed(s->vx, s->ax, dt, n);
    vec_advance_relaxed(s->vy, s->ay, dt, n);
    vec_advance_relaxed(s->vz, s->az, dt, n);
    vec_advance_relaxed(s->px, s->vx, dt, n);
    vec_advance_relaxed(s->py, s->vy, dt, n);
    vec_advance_relaxed(s->pz, s->vz, dt, n);

    for (int32_t i = 0; i < n; i++) {
        if (s->px[i] < 0.05f) { s->px[i] = 0.05f; s->vx[i] *= -0.4f; }
        if (s->px[i] > 0.95f) { s->px[i] = 0.95f; s->vx[i] *= -0.4f; }
        if (s->py[i] < 0.05f) { s->py[i] = 0.05f; s->vy[i] *= -0.4f; }
        if (s->py[i] > 0.95f) { s->py[i] = 0.95f; s->vy[i] *= -0.4f; }
        if (s->pz[i] < 0.05f) { s->pz[i] = 0.05f; s->vz[i] *= -0.4f; }
        if (s->pz[i] > 0.95f) { s->pz[i] = 0.95f; s->vz[i] *= -0.4f; }
    }
}

float mp_compute_mixing_entropy(const MultiphaseSph *s) {
    float ent = 0.0f;
    for (int32_t i = 0; i < s->count; i++) {
        for (int k = 0; k < MP_NPHASES; k++) {
            float a = s->alpha[i * 3 + k];
            if (a > 1e-5f) ent -= a * logf(a);
        }
    }
    return ent / (float)s->count;
}
