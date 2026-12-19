#include "stft_ducker.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "kiss_fftr.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define NUM_BARK_BANDS 24

typedef struct {
    float window[DUCK_FFT_N];
    float sc_re[DUCK_HALF_N + 4];
    float sc_im[DUCK_HALF_N + 4];
    float mus_re[DUCK_HALF_N + 4];
    float mus_im[DUCK_HALF_N + 4];
    float sc_energy[DUCK_HALF_N + 4];
    float mus_energy[DUCK_HALF_N + 4];
    float target_gain[DUCK_HALF_N + 4];
    float smooth_gain[DUCK_HALF_N + 4];
    float attack_coeff[DUCK_HALF_N + 4];
    float release_coeff[DUCK_HALF_N + 4];
    int32_t band_bounds[NUM_BARK_BANDS + 1];
    uint32_t attenuated_count;
} DuckerContext;

static void apply_window_rsimd(const float *pcm, const float *win, float *out) {
    const v128_t zero = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < DUCK_FFT_N; i += 4) {
        v128_t vp = wasm_v128_load(&pcm[i]);
        v128_t vw = wasm_v128_load(&win[i]);
        wasm_v128_store(&out[i], wasm_f32x4_relaxed_madd(vp, vw, zero));
    }
}

static void compute_target_gains_rsimd(DuckerContext *ctx) {
    const v128_t eps = wasm_f32x4_splat(1.0e-4f);
    const v128_t one = wasm_f32x4_splat(1.0f);
    const v128_t min_g = wasm_f32x4_splat(0.18f);
    const v128_t thresh = wasm_f32x4_splat(0.04f);
    const v128_t slope = wasm_f32x4_splat(0.85f);

    for (int k = 0; k < DUCK_HALF_N; k += 4) {
        v128_t sr = wasm_v128_load(&ctx->sc_re[k]);
        v128_t si = wasm_v128_load(&ctx->sc_im[k]);
        v128_t mr = wasm_v128_load(&ctx->mus_re[k]);
        v128_t mi = wasm_v128_load(&ctx->mus_im[k]);

        v128_t se = wasm_f32x4_relaxed_madd(si, si, wasm_f32x4_mul(sr, sr));
        v128_t me = wasm_f32x4_relaxed_madd(mi, mi, wasm_f32x4_mul(mr, mr));
        wasm_v128_store(&ctx->sc_energy[k], se);
        wasm_v128_store(&ctx->mus_energy[k], me);

        // Spectral dominance ratio R_k = E_dialogue(k) / (E_music(k) + E_dialogue(k) + eps)
        v128_t denom = wasm_f32x4_add(wasm_f32x4_add(se, me), eps);
        v128_t ratio = wasm_f32x4_div(se, denom);

        // Compute target gain when sidechain exceeds threshold via relaxed_laneselect
        v128_t active_mask = wasm_f32x4_gt(se, thresh);
        v128_t atten = wasm_f32x4_sub(one, wasm_f32x4_mul(ratio, slope));
        v128_t clamped = wasm_f32x4_relaxed_min(one, wasm_f32x4_relaxed_max(atten, min_g));
        v128_t gain = wasm_i32x4_relaxed_laneselect(clamped, one, active_mask);
        wasm_v128_store(&ctx->target_gain[k], gain);
    }
    ctx->target_gain[DUCK_HALF_N] = 1.0f;
}

/*
 * Mutually tail-recursive per-Bark-band attack/release envelope smoother.
 * Uses Wasm 3.0 __attribute__((musttail)) for O(1) stack recursion across bands.
 */
__attribute__((noinline))
static uint64_t smooth_band_odd(DuckerContext *ctx, int32_t band_idx, uint64_t acc_hash);

__attribute__((noinline))
static uint64_t smooth_band_step(DuckerContext *ctx, int32_t band_idx, uint64_t acc_hash) {
    int32_t lo = ctx->band_bounds[band_idx];
    int32_t hi = ctx->band_bounds[band_idx + 1];

    // Neighborhood 3-tap spectral bleed smoothing across adjacent bins in band
    for (int32_t k = lo; k < hi; k++) {
        float t_mid = ctx->target_gain[k];
        float t_l = (k > 0) ? ctx->target_gain[k - 1] : t_mid;
        float t_r = (k + 1 < DUCK_HALF_N) ? ctx->target_gain[k + 1] : t_mid;
        float tgt = 0.25f * t_l + 0.50f * t_mid + 0.25f * t_r;

        float prev = ctx->smooth_gain[k];
        float coeff = (tgt < prev) ? ctx->attack_coeff[k] : ctx->release_coeff[k];
        float next = coeff * prev + (1.0f - coeff) * tgt;
        ctx->smooth_gain[k] = next;

        if (next < 0.85f) {
            ctx->attenuated_count++;
        }
        int32_t qg = (int32_t)(next * 1000.0f);
        acc_hash = (acc_hash ^ (uint64_t)qg) * 1099511628211ULL;
    }
    return acc_hash;
}

__attribute__((noinline))
static uint64_t smooth_band_tailcall(
    DuckerContext *ctx,
    int32_t band_idx,
    uint64_t acc_hash
) {
    if (band_idx >= NUM_BARK_BANDS) {
        return acc_hash;
    }
    acc_hash = smooth_band_step(ctx, band_idx, acc_hash);
    __attribute__((musttail))
    return smooth_band_odd(ctx, band_idx + 1, acc_hash);
}

__attribute__((noinline))
static uint64_t smooth_band_odd(
    DuckerContext *ctx,
    int32_t band_idx,
    uint64_t acc_hash
) {
    if (band_idx >= NUM_BARK_BANDS) {
        return acc_hash;
    }
    acc_hash = smooth_band_step(ctx, band_idx, acc_hash);
    __attribute__((musttail))
    return smooth_band_tailcall(ctx, band_idx + 1, acc_hash);
}

static void apply_ducking_and_mix_rsimd(
    const DuckerContext *ctx,
    kiss_fft_cpx *out_spec
) {
    for (int k = 0; k < DUCK_HALF_N; k += 4) {
        v128_t g = wasm_v128_load(&ctx->smooth_gain[k]);
        v128_t mr = wasm_v128_load(&ctx->mus_re[k]);
        v128_t mi = wasm_v128_load(&ctx->mus_im[k]);
        v128_t sr = wasm_v128_load(&ctx->sc_re[k]);
        v128_t si = wasm_v128_load(&ctx->sc_im[k]);

        v128_t yr = wasm_f32x4_relaxed_madd(mr, g, sr);
        v128_t yi = wasm_f32x4_relaxed_madd(mi, g, si);

        float tmp_r[4];
        float tmp_i[4];
        wasm_v128_store(tmp_r, yr);
        wasm_v128_store(tmp_i, yi);
        for (int j = 0; j < 4; j++) {
            out_spec[k + j].r = tmp_r[j];
            out_spec[k + j].i = tmp_i[j];
        }
    }
    out_spec[DUCK_HALF_N].r = ctx->mus_re[DUCK_HALF_N] + ctx->sc_re[DUCK_HALF_N];
    out_spec[DUCK_HALF_N].i = 0.0f;
}

DuckStats run_spectral_ducking_suite(void) {
    DuckerContext *ctx = (DuckerContext *)glorp_calloc(1, sizeof(DuckerContext));
    float *music = (float *)glorp_calloc(DUCK_SAMPLES, sizeof(float));
    float *voice = (float *)glorp_calloc(DUCK_SAMPLES, sizeof(float));
    float *mix_out = (float *)glorp_calloc(DUCK_SAMPLES, sizeof(float));
    float *time_in = (float *)glorp_calloc(DUCK_FFT_N, sizeof(float));
    float *time_out = (float *)glorp_calloc(DUCK_FFT_N, sizeof(float));

    kiss_fft_cpx *spec_mus = (kiss_fft_cpx *)glorp_calloc(DUCK_HALF_N + 2, sizeof(kiss_fft_cpx));
    kiss_fft_cpx *spec_sc = (kiss_fft_cpx *)glorp_calloc(DUCK_HALF_N + 2, sizeof(kiss_fft_cpx));
    kiss_fft_cpx *spec_mix = (kiss_fft_cpx *)glorp_calloc(DUCK_HALF_N + 2, sizeof(kiss_fft_cpx));

    kiss_fftr_cfg fwd_cfg = kiss_fftr_alloc(DUCK_FFT_N, 0, NULL, NULL);
    kiss_fftr_cfg inv_cfg = kiss_fftr_alloc(DUCK_FFT_N, 1, NULL, NULL);

    // 1. Sqrt-Hann window for 75%-overlap WOLA (sum of squared windows = 2.0 -> 0.5x scale)
    const double two_pi = 2.0 * M_PI;
    for (int n = 0; n < DUCK_FFT_N; n++) {
        double h = 0.5 * (1.0 - cos(two_pi * (double)n / (double)DUCK_FFT_N));
        ctx->window[n] = (float)sqrt(h);
    }

    // Frequency-dependent attack (fast 4ms) and release (45ms low -> 20ms high)
    for (int k = 0; k <= DUCK_HALF_N; k++) {
        ctx->smooth_gain[k] = 1.0f;
        ctx->attack_coeff[k] = 0.35f;
        ctx->release_coeff[k] = 0.88f - 0.14f * ((float)k / (float)DUCK_HALF_N);
    }

    const int bounds[NUM_BARK_BANDS + 1] = {
        0, 2, 4, 6, 8, 11, 14, 18, 23, 29, 36, 45,
        56, 70, 88, 110, 136, 170, 212, 264, 324, 392, 452, 484, DUCK_HALF_N
    };
    memcpy(ctx->band_bounds, bounds, sizeof(bounds));

    // 2. Synthesize music bed (rich broadband chord + bass + high shimmer) and dialogue bursts
    uint32_t rng = 0xa5a55a5aU;
    for (int n = 0; n < DUCK_SAMPLES; n++) {
        float t = (float)n / DUCK_SR;
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        float noise = ((float)((int32_t)(rng & 0xffffU) - 32768)) / 32768.0f;

        // Dense music bed across all frequencies
        music[n] = 0.25f * sinf((float)two_pi * 110.0f * t)
                 + 0.22f * sinf((float)two_pi * 330.0f * t)
                 + 0.22f * sinf((float)two_pi * 660.0f * t)
                 + 0.20f * sinf((float)two_pi * 1500.0f * t)
                 + 0.18f * sinf((float)two_pi * 2400.0f * t)
                 + 0.14f * sinf((float)two_pi * 6800.0f * t)
                 + 0.04f * noise;

        // Dialogue active in frames 10..26 and 34..44 (speech formants 450, 1450, 2400 Hz)
        int f_approx = n / DUCK_HOP_N;
        if ((f_approx >= 10 && f_approx < 26) || (f_approx >= 34 && f_approx < 44)) {
            voice[n] = 0.42f * sinf((float)two_pi * 450.0f * t)
                     + 0.38f * sinf((float)two_pi * 1450.0f * t)
                     + 0.30f * sinf((float)two_pi * 2400.0f * t);
        } else {
            voice[n] = 0.0f;
        }
    }

    uint64_t state_hash = 14695981039346656037ULL;
    double ducked_speech_band_e = 0.0;
    double orig_speech_band_e = 0.0;
    double silent_out_e = 0.0;
    double silent_in_e = 0.0;

    // 3. Process STFT frames
    const float inv_wola = 1.0f / (2.0f * (float)DUCK_FFT_N);
    for (int f = 0; f < DUCK_FRAMES; f++) {
        int base = f * DUCK_HOP_N;

        // Music STFT
        apply_window_rsimd(&music[base], ctx->window, time_in);
        kiss_fftr(fwd_cfg, time_in, spec_mus);
        for (int k = 0; k <= DUCK_HALF_N; k++) {
            ctx->mus_re[k] = spec_mus[k].r;
            ctx->mus_im[k] = spec_mus[k].i;
        }

        // Sidechain dialogue STFT
        apply_window_rsimd(&voice[base], ctx->window, time_in);
        kiss_fftr(fwd_cfg, time_in, spec_sc);
        for (int k = 0; k <= DUCK_HALF_N; k++) {
            ctx->sc_re[k] = spec_sc[k].r;
            ctx->sc_im[k] = spec_sc[k].i;
        }

        // Compute target gains via relaxed-SIMD & smooth via tail-call recursion
        compute_target_gains_rsimd(ctx);
        state_hash = smooth_band_tailcall(ctx, 0, state_hash);

        // Track attenuation during dialogue-active vs silent frames (speech formant bins 10..65)
        if (f >= 14 && f < 24) {
            for (int k = 10; k <= 65; k++) {
                float g = ctx->smooth_gain[k];
                float me = ctx->mus_energy[k];
                orig_speech_band_e += (double)me;
                ducked_speech_band_e += (double)(me * g * g);
            }
        } else if (f >= 2 && f < 8) {
            for (int k = 10; k <= 65; k++) {
                float g = ctx->smooth_gain[k];
                float me = ctx->mus_energy[k];
                silent_in_e += (double)me;
                silent_out_e += (double)(me * g * g);
            }
        }

        apply_ducking_and_mix_rsimd(ctx, spec_mix);
        kiss_fftri(inv_cfg, spec_mix, time_out);

        // Overlap-add synthesis
        for (int n = 0; n < DUCK_FFT_N; n++) {
            mix_out[base + n] += time_out[n] * ctx->window[n] * inv_wola;
        }
    }

    DuckStats st;
    st.checksum = XXH64(mix_out, DUCK_SAMPLES * sizeof(float), state_hash);
    st.ducked_formant_ratio = (float)(ducked_speech_band_e / (orig_speech_band_e + 1e-9));
    st.silent_pass_ratio = (float)(silent_out_e / (silent_in_e + 1e-9));
    st.attenuated_bins = ctx->attenuated_count;
    return st;
}
