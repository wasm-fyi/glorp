#include "fdn.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static const float COPRIME_DELAYS[FDN_CHANNELS] = {
    631.0f, 827.0f, 1069.0f, 1361.0f,
    1721.0f, 2179.0f, 2749.0f, 3467.0f
};

static const float LFO_RATES_HZ[FDN_CHANNELS] = {
    0.31f, 0.43f, 0.57f, 0.69f, 0.83f, 0.97f, 1.13f, 1.29f
};

void fdn_init(FdnReverb *fdn, float sample_rate, float rt60_sec, float damping_hz) {
    memset(fdn, 0, sizeof(*fdn));

    float damp_c = expf(-2.0f * (float)M_PI * damping_hz / sample_rate);
    for (size_t ch = 0; ch < FDN_CHANNELS; ++ch) {
        fdn->base_delay[ch] = COPRIME_DELAYS[ch];
        fdn->lfo_phase[ch] = (float)ch * 0.125f;
        fdn->lfo_inc[ch] = LFO_RATES_HZ[ch] / sample_rate;
        fdn->lfo_depth[ch] = 3.5f + 0.4f * (float)ch;

        /* RT60 gain: 10^(-3 * delay_samples / (sample_rate * rt60)) */
        float exponent = -3.0f * COPRIME_DELAYS[ch] / (sample_rate * rt60_sec);
        fdn->fb_gain[ch] = powf(10.0f, exponent);
        fdn->damp_coeff[ch] = damp_c + 0.015f * (float)ch;
        if (fdn->damp_coeff[ch] > 0.95f) fdn->damp_coeff[ch] = 0.95f;
    }

    fdn->wet_mix = 0.48f;
    fdn->dry_mix = 0.72f;
}

/* Fast Walsh-Hadamard 8x8 lossless orthogonal mixing via SIMD128 (H8 / sqrt(8)). */
static inline void hadamard8_simd(const float in[8], float out[8]) {
    const float inv_sqrt8 = 0.35355339059327373f;
    v128_t lo = wasm_v128_load(&in[0]); /* [0, 1, 2, 3] */
    v128_t hi = wasm_v128_load(&in[4]); /* [4, 5, 6, 7] */

    /* Stage 1: pair butterflies (0,1), (2,3) and (4,5), (6,7) */
    v128_t lo_swap1 = wasm_i32x4_shuffle(lo, lo, 1, 0, 3, 2);
    v128_t hi_swap1 = wasm_i32x4_shuffle(hi, hi, 1, 0, 3, 2);
    v128_t lo_neg1 = wasm_f32x4_mul(lo, wasm_f32x4_make(1.0f, -1.0f, 1.0f, -1.0f));
    v128_t hi_neg1 = wasm_f32x4_mul(hi, wasm_f32x4_make(1.0f, -1.0f, 1.0f, -1.0f));
    v128_t lo_neg1_s = wasm_f32x4_mul(lo_swap1, wasm_f32x4_make(1.0f, -1.0f, 1.0f, -1.0f));
    v128_t hi_neg1_s = wasm_f32x4_mul(hi_swap1, wasm_f32x4_make(1.0f, -1.0f, 1.0f, -1.0f));
    /* [a0+a1, a0-a1, a2+a3, a2-a3] */
    v128_t s1_lo = wasm_f32x4_add(lo_neg1, lo_neg1_s);
    /* Wait: [a0+a1, (-a1)+a0, a2+a3, (-a3)+a2]! Fix sign for lanes 1 & 3: a0 - a1 = a0 + (-a1) */
    /* Actually lo_neg1 = [a0, -a1, a2, -a3], lo_swap1 = [a1, a0, a3, a2] -> sum = [a0+a1, a0-a1, a2+a3, a2-a3]! */
    s1_lo = wasm_f32x4_add(lo_neg1, lo_swap1);
    v128_t s1_hi = wasm_f32x4_add(hi_neg1, hi_swap1);
    (void)lo_neg1_s;
    (void)hi_neg1_s;

    /* Stage 2: stride-2 butterflies (0,2), (1,3) and (4,6), (5,7) */
    v128_t lo_swap2 = wasm_i32x4_shuffle(s1_lo, s1_lo, 2, 3, 0, 1);
    v128_t hi_swap2 = wasm_i32x4_shuffle(s1_hi, s1_hi, 2, 3, 0, 1);
    v128_t lo_neg2 = wasm_f32x4_mul(s1_lo, wasm_f32x4_make(1.0f, 1.0f, -1.0f, -1.0f));
    v128_t hi_neg2 = wasm_f32x4_mul(s1_hi, wasm_f32x4_make(1.0f, 1.0f, -1.0f, -1.0f));
    v128_t s2_lo = wasm_f32x4_add(lo_neg2, lo_swap2);
    v128_t s2_hi = wasm_f32x4_add(hi_neg2, hi_swap2);

    /* Stage 3: stride-4 butterfly between s2_lo and s2_hi */
    v128_t scale = wasm_f32x4_splat(inv_sqrt8);
    v128_t res_lo = wasm_f32x4_mul(wasm_f32x4_add(s2_lo, s2_hi), scale);
    v128_t res_hi = wasm_f32x4_mul(wasm_f32x4_sub(s2_lo, s2_hi), scale);

    wasm_v128_store(&out[0], res_lo);
    wasm_v128_store(&out[4], res_hi);
}

/* Triangle LFO (fast branchless modulation without sinf per channel per sample) */
static inline float tri_lfo(float phase) {
    float x = phase * 4.0f;
    if (x < 1.0f) return x;
    if (x < 3.0f) return 2.0f - x;
    return x - 4.0f;
}

void fdn_process_stereo(FdnReverb *fdn, float in_l, float in_r, float *out_l, float *out_r) {
    float mono = 0.5f * (in_l + in_r);

    /* Early reflections multitap */
    fdn->early_buf[fdn->early_pos] = mono;
    static const uint32_t early_taps[6] = { 137, 293, 479, 701, 967, 1303 };
    static const float early_g_l[6] = { 0.34f, -0.21f, 0.18f, -0.11f, 0.09f, -0.06f };
    static const float early_g_r[6] = { -0.26f, 0.29f, -0.15f, 0.14f, -0.08f, 0.07f };
    float early_l = 0.0f;
    float early_r = 0.0f;
    for (int t = 0; t < 6; ++t) {
        uint32_t idx = (fdn->early_pos + EARLY_BUF_LEN - early_taps[t]) & EARLY_BUF_MASK;
        float s = fdn->early_buf[idx];
        early_l += s * early_g_l[t];
        early_r += s * early_g_r[t];
    }
    fdn->early_pos = (fdn->early_pos + 1u) & EARLY_BUF_MASK;

    /* 1. Read 8 modulated interpolated delay lines */
    float delayed[FDN_CHANNELS] __attribute__((aligned(16)));
    uint32_t wp = fdn->write_pos;
    for (size_t ch = 0; ch < FDN_CHANNELS; ++ch) {
        fdn->lfo_phase[ch] += fdn->lfo_inc[ch];
        if (fdn->lfo_phase[ch] >= 1.0f) fdn->lfo_phase[ch] -= 1.0f;

        float d = fdn->base_delay[ch] + fdn->lfo_depth[ch] * tri_lfo(fdn->lfo_phase[ch]);
        uint32_t d_int = (uint32_t)d;
        float frac = d - (float)d_int;

        uint32_t i0 = (wp + FDN_MAX_DELAY - d_int) & FDN_DELAY_MASK;
        uint32_t i1 = (i0 + FDN_MAX_DELAY - 1u) & FDN_DELAY_MASK;
        float s0 = fdn->lines[ch][i0];
        float s1 = fdn->lines[ch][i1];
        delayed[ch] = s0 + frac * (s1 - s0);
    }

    /* 2. 1-pole wall/air damping filters & RT60 gain in SIMD128 (2 x 4-lane) */
    float damped[FDN_CHANNELS] __attribute__((aligned(16)));
    v128_t one = wasm_f32x4_splat(1.0f);
    for (size_t g = 0; g < 2; ++g) {
        size_t off = g * 4;
        v128_t x = wasm_v128_load(&delayed[off]);
        v128_t c = wasm_v128_load(&fdn->damp_coeff[off]);
        v128_t st = wasm_v128_load(&fdn->damp_state[off]);
        v128_t gain = wasm_v128_load(&fdn->fb_gain[off]);

        /* st_new = (1 - c) * x + c * st */
        v128_t st_new = wasm_f32x4_add(
            wasm_f32x4_mul(wasm_f32x4_sub(one, c), x),
            wasm_f32x4_mul(c, st)
        );
        wasm_v128_store(&fdn->damp_state[off], st_new);
        wasm_v128_store(&damped[off], wasm_f32x4_mul(st_new, gain));
    }

    /* 3. Lossless 8x8 Hadamard feedback mixing matrix */
    float mixed[FDN_CHANNELS] __attribute__((aligned(16)));
    hadamard8_simd(damped, mixed);

    /* 4. Inject stereo input into delay lines and write back */
    float inj_l = in_l * 0.35f + early_l * 0.25f;
    float inj_r = in_r * 0.35f + early_r * 0.25f;
    for (size_t ch = 0; ch < FDN_CHANNELS; ++ch) {
        float inj = (ch & 1u) ? inj_r : inj_l;
        fdn->lines[ch][wp] = mixed[ch] + inj;
    }
    fdn->write_pos = (wp + 1u) & FDN_DELAY_MASK;

    /* 5. Decorrelated stereo output tap projection */
    float wet_l = (delayed[0] + delayed[2] - delayed[4] + delayed[6]) * 0.38f + early_l * 0.45f;
    float wet_r = (delayed[1] - delayed[3] + delayed[5] + delayed[7]) * 0.38f + early_r * 0.45f;

    *out_l = fdn->dry_mix * in_l + fdn->wet_mix * wet_l;
    *out_r = fdn->dry_mix * in_r + fdn->wet_mix * wet_r;
}
