#include "kcf.hpp"
#include <math.h>
#include <wasm_simd128.h>

void fft2d_init(Fft2DPlan *plan) {
    int dims[2] = {KCF_N, KCF_N};
    plan->fwd = kiss_fftnd_alloc(dims, 2, 0, nullptr, nullptr);
    plan->inv = kiss_fftnd_alloc(dims, 2, 1, nullptr, nullptr);
    plan->tmp_in = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
    plan->tmp_out = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
}

void fft2d_forward_channels(Fft2DPlan *plan, const float *spatial, int channels, kiss_fft_cpx *freq_out) {
    for (int c = 0; c < channels; c++) {
        const float *src = &spatial[c * KCF_AREA];
        kiss_fft_cpx *dst = &freq_out[c * KCF_AREA];
        for (int i = 0; i < KCF_AREA; i++) {
            plan->tmp_in[i].r = src[i];
            plan->tmp_in[i].i = 0.0f;
        }
        kiss_fftnd(plan->fwd, plan->tmp_in, dst);
    }
}

static float sum_squared_norm_simd(const float *buf, int len) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < len; i += 4) {
        v128_t v = wasm_v128_load(&buf[i]);
        acc = wasm_f32x4_relaxed_madd(v, v, acc);
    }
    return wasm_f32x4_extract_lane(acc, 0)
         + wasm_f32x4_extract_lane(acc, 1)
         + wasm_f32x4_extract_lane(acc, 2)
         + wasm_f32x4_extract_lane(acc, 3);
}

void gaussian_correlation_fft(Fft2DPlan *plan,
                              const float *x_spatial, const kiss_fft_cpx *x_hat,
                              const float *z_spatial, const kiss_fft_cpx *z_hat,
                              float sigma, kiss_fft_cpx *k_hat_out,
                              kiss_fft_cpx *accum_buf) {
    float xx = sum_squared_norm_simd(x_spatial, KCF_FEAT_LEN);
    float zz = (x_spatial == z_spatial) ? xx : sum_squared_norm_simd(z_spatial, KCF_FEAT_LEN);

    for (int i = 0; i < KCF_AREA; i++) {
        accum_buf[i].r = 0.0f;
        accum_buf[i].i = 0.0f;
    }

    /* Cross-channel Fourier correlation: sum_c X_c * conj(Z_c) */
    for (int c = 0; c < KCF_CHANNELS; c++) {
        const kiss_fft_cpx *xh = &x_hat[c * KCF_AREA];
        const kiss_fft_cpx *zh = &z_hat[c * KCF_AREA];
        for (int i = 0; i < KCF_AREA; i += 2) {
            /* Process 2 complex numbers per 128-bit lane pair */
            float xr0 = xh[i].r, xi0 = xh[i].i;
            float zr0 = zh[i].r, zi0 = zh[i].i;
            float xr1 = xh[i + 1].r, xi1 = xh[i + 1].i;
            float zr1 = zh[i + 1].r, zi1 = zh[i + 1].i;

            v128_t vx_r = wasm_f32x4_make(xr0, xr1, xi0, xi1);
            v128_t vz_r = wasm_f32x4_make(zr0, zr1, zi0, zi1);
            v128_t vx_ir = wasm_f32x4_make(xi0, xi1, xr0, xr1);
            v128_t vz_ri = wasm_f32x4_make(zi0, zi1, -zr0, -zr1);

            v128_t prod = wasm_f32x4_relaxed_madd(vx_r, vz_r, wasm_f32x4_mul(vx_ir, vz_ri));
            accum_buf[i].r += wasm_f32x4_extract_lane(prod, 0);
            accum_buf[i + 1].r += wasm_f32x4_extract_lane(prod, 1);
            accum_buf[i].i += wasm_f32x4_extract_lane(prod, 2);
            accum_buf[i + 1].i += wasm_f32x4_extract_lane(prod, 3);
        }
    }

    kiss_fftnd(plan->inv, accum_buf, plan->tmp_out);

    const float inv_area = 1.0f / (float)KCF_AREA;
    const float inv_feat = 1.0f / (float)KCF_FEAT_LEN;
    const float neg_inv_sigma2 = -1.0f / (sigma * sigma);
    const float norm_energy = xx + zz;

    for (int i = 0; i < KCF_AREA; i++) {
        float xy = plan->tmp_out[i].r * inv_area;
        float dist = (norm_energy - 2.0f * xy) * inv_feat;
        if (dist < 0.0f) dist = 0.0f;
        plan->tmp_in[i].r = expf(neg_inv_sigma2 * dist);
        plan->tmp_in[i].i = 0.0f;
    }

    kiss_fftnd(plan->fwd, plan->tmp_in, k_hat_out);
}
