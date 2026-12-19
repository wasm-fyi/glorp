#include "vocoder.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

void BarkVocoder::init(float sample_rate) {
    memset(mod_s1a, 0, sizeof(mod_s1a));
    memset(mod_s2a, 0, sizeof(mod_s2a));
    memset(mod_s1b, 0, sizeof(mod_s1b));
    memset(mod_s2b, 0, sizeof(mod_s2b));
    memset(car_s1a, 0, sizeof(car_s1a));
    memset(car_s2a, 0, sizeof(car_s2a));
    memset(car_s1b, 0, sizeof(car_s1b));
    memset(car_s2b, 0, sizeof(car_s2b));
    memset(env_sq, 0, sizeof(env_sq));

    // Distribute 32 bands evenly on the Bark scale from z = 1.0 (~100 Hz) to z = 22.0 (~9400 Hz)
    const float z_min = 1.0f;
    const float z_max = 22.0f;
    for (size_t i = 0; i < NUM_BANDS; ++i) {
        float t = static_cast<float>(i) / static_cast<float>(NUM_BANDS - 1);
        float z = z_min + t * (z_max - z_min);
        // Traunmueller Bark-to-Hz inverse formula
        float fc = 1960.0f * (z + 0.53f) / (26.28f - z);
        if (fc > sample_rate * 0.43f) fc = sample_rate * 0.43f;

        // Critical bandwidth ~ 25 + 75 * (1 + 1.4*(fc/1000)^2)^0.69 -> Q factor ~ fc / CBW
        float fk = fc / 1000.0f;
        float cbw = 25.0f + 75.0f * powf(1.0f + 1.4f * fk * fk, 0.69f);
        float q = (fc / cbw) * 1.45f; // slightly sharper for 32-band separation
        if (q < 2.2f) q = 2.2f;

        float w0 = 2.0f * static_cast<float>(M_PI) * fc / sample_rate;
        float sin_w0 = sinf(w0);
        float cos_w0 = cosf(w0);
        float alpha = sin_w0 / (2.0f * q);
        float a0_inv = 1.0f / (1.0f + alpha);

        b0[i] = alpha * a0_inv;
        b2[i] = -alpha * a0_inv;
        a1[i] = (-2.0f * cos_w0) * a0_inv;
        a2[i] = (1.0f - alpha) * a0_inv;

        // Faster envelope tracking at high frequencies, smoother at low frequencies
        float att_ms = 5.0f + 10.0f * (1.0f - t);
        float rel_ms = 18.0f + 35.0f * (1.0f - t);
        attack[i] = 1.0f - expf(-1.0f / (0.001f * att_ms * sample_rate));
        release[i] = 1.0f - expf(-1.0f / (0.001f * rel_ms * sample_rate));

        // Slight high-band presence tilt for intelligible speech articulation
        band_gain[i] = 0.85f + 0.65f * t;
    }
}

static inline v128_t biquad_bp_step4(
    v128_t x,
    v128_t vb0,
    v128_t vb2,
    v128_t va1,
    v128_t va2,
    float *s1_ptr,
    float *s2_ptr
) {
    v128_t s1 = wasm_v128_load(s1_ptr);
    v128_t s2 = wasm_v128_load(s2_ptr);
    // Direct Form II Transposed: y = b0*x + s1; s1' = -a1*y + s2; s2' = b2*x - a2*y (since b1 == 0)
    v128_t y = wasm_f32x4_add(wasm_f32x4_mul(vb0, x), s1);
    v128_t ns1 = wasm_f32x4_sub(s2, wasm_f32x4_mul(va1, y));
    v128_t ns2 = wasm_f32x4_sub(wasm_f32x4_mul(vb2, x), wasm_f32x4_mul(va2, y));
    wasm_v128_store(s1_ptr, ns1);
    wasm_v128_store(s2_ptr, ns2);
    return y;
}

float BarkVocoder::process_sample(float mod_sample, float car_sample) {
    const v128_t v_mod = wasm_f32x4_splat(mod_sample);
    const v128_t v_car = wasm_f32x4_splat(car_sample);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_eps = wasm_f32x4_splat(1e-7f);
    v128_t acc = wasm_f32x4_splat(0.0f);

    for (size_t g = 0; g < SIMD_GROUPS; ++g) {
        const size_t off = g * 4;
        const v128_t vb0 = wasm_v128_load(&b0[off]);
        const v128_t vb2 = wasm_v128_load(&b2[off]);
        const v128_t va1 = wasm_v128_load(&a1[off]);
        const v128_t va2 = wasm_v128_load(&a2[off]);

        // 4th-order bandpass on modulator (two cascaded 2nd-order stages)
        v128_t m1 = biquad_bp_step4(v_mod, vb0, vb2, va1, va2, &mod_s1a[off], &mod_s2a[off]);
        v128_t m2 = biquad_bp_step4(m1, vb0, vb2, va1, va2, &mod_s1b[off], &mod_s2b[off]);

        // Squared signal energy & asymmetric attack/release RMS follower
        v128_t m_sq = wasm_f32x4_mul(m2, m2);
        v128_t prev_sq = wasm_v128_load(&env_sq[off]);
        v128_t att = wasm_v128_load(&attack[off]);
        v128_t rel = wasm_v128_load(&release[off]);
        v128_t is_att = wasm_f32x4_gt(m_sq, prev_sq);
        v128_t coeff = wasm_v128_bitselect(att, rel, is_att);
        v128_t next_sq = wasm_f32x4_add(
            wasm_f32x4_mul(coeff, m_sq),
            wasm_f32x4_mul(wasm_f32x4_sub(v_one, coeff), prev_sq)
        );
        wasm_v128_store(&env_sq[off], next_sq);
        v128_t rms = wasm_f32x4_sqrt(wasm_f32x4_add(next_sq, v_eps));

        // 4th-order bandpass on carrier
        v128_t c1 = biquad_bp_step4(v_car, vb0, vb2, va1, va2, &car_s1a[off], &car_s2a[off]);
        v128_t c2 = biquad_bp_step4(c1, vb0, vb2, va1, va2, &car_s1b[off], &car_s2b[off]);

        // Imprint modulator envelope onto carrier band with Bark tilt gain
        v128_t gain = wasm_v128_load(&band_gain[off]);
        v128_t shaped = wasm_f32x4_mul(wasm_f32x4_mul(c2, rms), gain);
        acc = wasm_f32x4_add(acc, shaped);
    }

    // Horizontal sum of 4 lanes
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return (tmp[0] + tmp[1] + tmp[2] + tmp[3]) * 2.2f;
}

void SpeechAndSynthSource::init(uint64_t seed) {
    mod_f0_ph = 0.0f;
    car_ph[0] = 0.0f;
    car_ph[1] = 0.17f;
    car_ph[2] = 0.39f;
    car_ph[3] = 0.61f;
    rng = seed;
}

static inline float next_noise(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng);
    float u = static_cast<float>(static_cast<uint32_t>(z >> 40)) / 16777216.0f;
    return u * 2.0f - 1.0f;
}

void SpeechAndSynthSource::next_pair(size_t idx, float sample_rate, float *out_mod, float *out_car) {
    float t = static_cast<float>(idx) / sample_rate;

    // Modulator: vowel-articulated speech formant pulse + aspirated sibilance
    float f0 = 128.0f + 22.0f * sinf(t * 14.0f);
    mod_f0_ph += f0 / sample_rate;
    if (mod_f0_ph >= 1.0f) mod_f0_ph -= 1.0f;
    float glottal = (mod_f0_ph < 0.25f) ? sinf(mod_f0_ph * 4.0f * static_cast<float>(M_PI)) : -0.15f;

    float f1 = 550.0f + 220.0f * sinf(t * 21.0f);
    float f2 = 1650.0f + 550.0f * cosf(t * 17.0f);
    float f3 = 2750.0f + 300.0f * sinf(t * 29.0f);
    float formants = 0.55f * sinf(2.0f * static_cast<float>(M_PI) * f1 * t) +
                     0.32f * sinf(2.0f * static_cast<float>(M_PI) * f2 * t) +
                     0.18f * sinf(2.0f * static_cast<float>(M_PI) * f3 * t);
    float noise = next_noise(&rng);
    float sibilant = ((idx & 511) > 380) ? 0.35f * noise : 0.04f * noise;
    *out_mod = 0.6f * glottal * (0.5f + 0.5f * formants) + 0.4f * formants + sibilant;

    // Carrier: rich 4-voice detuned sawtooth chord (C3, G3, Eb4, Bb4) + subtle breath
    const float car_freqs[4] = {130.81f, 196.00f, 311.13f, 466.16f};
    float car_sum = 0.0f;
    for (int v = 0; v < 4; ++v) {
        car_ph[v] += car_freqs[v] / sample_rate;
        if (car_ph[v] >= 1.0f) car_ph[v] -= 1.0f;
        car_sum += (2.0f * car_ph[v] - 1.0f) * 0.25f;
    }
    *out_car = car_sum * 0.85f + 0.06f * noise;
}
