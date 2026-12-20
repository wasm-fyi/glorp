#include "ocean.hpp"
#include "glorp_shim.h"
#include <math.h>

static constexpr float PI_F = 3.14159265358979323846f;
static constexpr float TWO_PI_F = 6.28318530717958647692f;

static inline float rand_uniform(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 40;
    float f = (float)u * (1.0f / 16777216.0f);
    return f < 1e-6f ? 1e-6f : (f > 0.999999f ? 0.999999f : f);
}

static void box_muller(uint64_t *rng, float &g0, float &g1) {
    float u1 = rand_uniform(rng);
    float u2 = rand_uniform(rng);
    float r = sqrtf(-2.0f * logf(u1));
    float theta = TWO_PI_F * u2;
    g0 = r * cosf(theta);
    g1 = r * sinf(theta);
}

static float phillips_spectrum(float kx, float kz, const OceanParams &p) {
    float k2 = kx * kx + kz * kz;
    if (k2 < 1e-10f) return 0.0f;
    float k = sqrtf(k2);

    float L_w = (p.wind_speed * p.wind_speed) / p.gravity;
    float k_L = k * L_w;
    float phillips = p.phillips_a * expf(-1.0f / (k_L * k_L)) / (k2 * k2);

    /* Directional alignment |dot(k_hat, w_hat)|^2 with swell suppression for opposing waves */
    float k_dot_w = (kx * p.wind_dir_x + kz * p.wind_dir_z) / k;
    float dir_factor = k_dot_w * k_dot_w;
    if (k_dot_w < 0.0f) {
        dir_factor *= 0.08f;
    }

    /* High-frequency capillary wave damping */
    float damp = expf(-k2 * p.damping_l * p.damping_l);
    return phillips * dir_factor * damp;
}

void ocean_init_spectrum(OceanSpectrum *spec, const OceanParams &params, uint64_t seed) {
    uint64_t rng = seed;
    const float inv_sqrt2 = 0.7071067811865475f;
    const float omega_0 = TWO_PI_F / 200.0f;

    /* First pass: wavevectors, dispersion relation, and base Gaussian amplitudes */
    for (int mz = 0; mz < OCEAN_N; mz++) {
        int nz = (mz < OCEAN_N / 2) ? mz : (mz - OCEAN_N);
        float kz = (TWO_PI_F * (float)nz) / params.patch_size;

        for (int mx = 0; mx < OCEAN_N; mx++) {
            int nx = (mx < OCEAN_N / 2) ? mx : (mx - OCEAN_N);
            float kx = (TWO_PI_F * (float)nx) / params.patch_size;

            int idx = mz * OCEAN_N + mx;
            spec->kx_arr[idx] = kx;
            spec->kz_arr[idx] = kz;

            float k = sqrtf(kx * kx + kz * kz);
            spec->inv_k_arr[idx] = (k > 1e-6f) ? (1.0f / k) : 0.0f;

            float w = sqrtf(params.gravity * k);
            spec->omega[idx] = floorf(w / omega_0) * omega_0;

            float ph = phillips_spectrum(kx, kz, params);
            float amp = sqrtf(ph) * inv_sqrt2;
            float xi_r = 0.0f, xi_i = 0.0f;
            box_muller(&rng, xi_r, xi_i);

            spec->h0_re[idx] = xi_r * amp;
            spec->h0_im[idx] = xi_i * amp;
        }
    }

    /* Second pass: populate conj(h0(-k)) for Hermitian conjugate symmetry */
    for (int mz = 0; mz < OCEAN_N; mz++) {
        int neg_mz = (OCEAN_N - mz) & (OCEAN_N - 1);
        for (int mx = 0; mx < OCEAN_N; mx++) {
            int neg_mx = (OCEAN_N - mx) & (OCEAN_N - 1);
            int idx = mz * OCEAN_N + mx;
            int neg_idx = neg_mz * OCEAN_N + neg_mx;
            spec->h0c_re[idx] =  spec->h0_re[neg_idx];
            spec->h0c_im[idx] = -spec->h0_im[neg_idx];
        }
    }
}
