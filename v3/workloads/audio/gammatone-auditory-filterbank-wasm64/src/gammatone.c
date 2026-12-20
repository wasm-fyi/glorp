#include "gammatone.h"
#include <math.h>
#include <string.h>

static float hz_to_erb(float f) {
    return 21.4f * logf(4.37f * (f / 1000.0f) + 1.0f) / logf(10.0f);
}

static float erb_to_hz(float erb) {
    return (powf(10.0f, erb / 21.4f) - 1.0f) * 1000.0f / 4.37f;
}

void gammatone_init(GammatoneBank *bank, float f_low, float f_high, float fs) {
    memset(bank, 0, sizeof(*bank));

    float erb_lo = hz_to_erb(f_low);
    float erb_hi = hz_to_erb(f_high);
    float two_pi = 2.0f * (float)M_PI;

    for (int g = 0; g < GT_GROUPS; g++) {
        float pre[4], pim[4], gn[4], ihc[4];
        for (int lane = 0; lane < 4; lane++) {
            int ch = g * 4 + lane;
            float frac = (float)ch / (float)(GT_CHANNELS - 1);
            float fc = erb_to_hz(erb_lo + frac * (erb_hi - erb_lo));
            float erb = 24.7f * (4.37f * (fc / 1000.0f) + 1.0f);
            float b = 1.019f * two_pi * erb;
            float r = expf(-b / fs);
            float w = two_pi * fc / fs;

            bank->center_freqs[ch] = fc;
            bank->erb_widths[ch] = erb;
            pre[lane] = r * cosf(w);
            pim[lane] = r * sinf(w);

            /* 4th-order resonance peak normalization (1 - r)^4 * 2 */
            float one_minus_r = 1.0f - r;
            float norm = one_minus_r * one_minus_r;
            gn[lane] = 2.0f * norm * norm;

            /* Inner hair-cell lowpass smoothing (~700 Hz envelope follower) */
            ihc[lane] = expf(-two_pi * 700.0f / fs);
        }
        bank->p_re[g] = wasm_f32x4_make(pre[0], pre[1], pre[2], pre[3]);
        bank->p_im[g] = wasm_f32x4_make(pim[0], pim[1], pim[2], pim[3]);
        bank->gain[g] = wasm_f32x4_make(gn[0], gn[1], gn[2], gn[3]);
        bank->ihc_coef[g] = wasm_f32x4_make(ihc[0], ihc[1], ihc[2], ihc[3]);
    }
}

void gammatone_process_block(
    GammatoneBank *bank,
    const int16_t *pcm_in,
    size_t num_samples,
    int16_t *cochleagram_out,
    float *bm_peak_out
) {
    v128_t accum_env[GT_GROUPS];
    v128_t peak_bm[GT_GROUPS];
    const v128_t zero = wasm_f32x4_splat(0.0f);
    const v128_t one = wasm_f32x4_splat(1.0f);
    const v128_t inv_32768 = wasm_f32x4_splat(1.0f / 32768.0f);

    for (int g = 0; g < GT_GROUPS; g++) {
        accum_env[g] = zero;
        peak_bm[g] = zero;
    }

    for (size_t n = 0; n < num_samples; n++) {
        /* Sign-extend 16-bit PCM sample to 32-bit int and normalize to [-1, 1) */
        int32_t s32 = (int32_t)pcm_in[n];
        v128_t x_re = wasm_f32x4_mul(wasm_f32x4_splat((float)s32), inv_32768);

        for (int g = 0; g < GT_GROUPS; g++) {
            v128_t pre = bank->p_re[g];
            v128_t pim = bank->p_im[g];

            v128_t in_re = x_re;
            v128_t in_im = zero;

            /* 4 cascaded complex 1-pole stages -> 4th-order gammatone response */
            for (int st = 0; st < GT_STAGES; st++) {
                v128_t sr = bank->s_re[g][st];
                v128_t si = bank->s_im[g][st];
                v128_t rot_re = wasm_f32x4_sub(wasm_f32x4_mul(pre, sr), wasm_f32x4_mul(pim, si));
                v128_t rot_im = wasm_f32x4_add(wasm_f32x4_mul(pre, si), wasm_f32x4_mul(pim, sr));
                in_re = wasm_f32x4_add(in_re, rot_re);
                in_im = wasm_f32x4_add(in_im, rot_im);
                bank->s_re[g][st] = in_re;
                bank->s_im[g][st] = in_im;
            }

            v128_t gn = bank->gain[g];
            v128_t bm = wasm_f32x4_mul(in_re, gn);
            v128_t abs_bm = wasm_f32x4_abs(bm);
            peak_bm[g] = wasm_f32x4_pmax(peak_bm[g], abs_bm);

            /* Instantaneous complex analytic envelope + inner-hair-cell smoothing */
            v128_t mag2 = wasm_f32x4_add(wasm_f32x4_mul(in_re, in_re), wasm_f32x4_mul(in_im, in_im));
            v128_t inst_env = wasm_f32x4_mul(wasm_f32x4_sqrt(mag2), gn);

            /* Half-wave rectified + smoothed IHC envelope */
            v128_t hwr = wasm_f32x4_pmax(bm, zero);
            v128_t alpha = bank->ihc_coef[g];
            v128_t one_minus_a = wasm_f32x4_sub(one, alpha);
            v128_t smoothed = wasm_f32x4_add(
                wasm_f32x4_mul(alpha, bank->ihc_env[g]),
                wasm_f32x4_mul(one_minus_a, wasm_f32x4_add(hwr, inst_env))
            );
            bank->ihc_env[g] = smoothed;
            accum_env[g] = wasm_f32x4_add(accum_env[g], smoothed);
        }
    }

    float inv_n = 1.0f / (float)num_samples;
    const v128_t scale = wasm_f32x4_splat(16384.0f);
    for (int g = 0; g < GT_GROUPS; g++) {
        v128_t mean_env = wasm_f32x4_mul(accum_env[g], wasm_f32x4_splat(inv_n));
        /* Loudness compression sqrt(mean_env) quantized to Q14 int16 */
        v128_t comp = wasm_f32x4_mul(wasm_f32x4_sqrt(mean_env), scale);
        v128_t q32 = wasm_i32x4_trunc_sat_f32x4(comp);
        int32_t lanes[4];
        wasm_v128_store(lanes, q32);
        float peaks[4];
        wasm_v128_store(peaks, peak_bm[g]);

        for (int l = 0; l < 4; l++) {
            int ch = g * 4 + l;
            int32_t v = lanes[l];
            if (v > 32767) v = 32767;
            if (v < -32768) v = -32768;
            cochleagram_out[ch] = (int16_t)v;
            bm_peak_out[ch] = peaks[l];
        }
    }
}
