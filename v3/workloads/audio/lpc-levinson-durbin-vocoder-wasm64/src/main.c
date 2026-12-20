#include "lpc_vocoder.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

#define NUM_FRAMES    40
#define TOTAL_SAMPLES (FRAME_LEN + (NUM_FRAMES - 1) * HOP_LEN)

static void synthesize_speech_corpus(float *pcm, size_t n) {
    float two_pi = 2.0f * (float)M_PI;
    float glottal_phase = 0.0f;
    float f1_z1 = 0.0f, f1_z2 = 0.0f;
    float f2_z1 = 0.0f, f2_z2 = 0.0f;
    uint32_t rng = 0x13572468U;

    for (size_t i = 0; i < n; i++) {
        float frac = (float)i / (float)n;
        /* Alternate voiced vowel segments and unvoiced fricative burst */
        bool voiced = !((frac >= 0.45f && frac < 0.60f) || (frac >= 0.85f && frac < 0.95f));

        float f0 = 125.0f + 35.0f * sinf(two_pi * 2.5f * frac);
        glottal_phase += f0 / VOC_SR;
        if (glottal_phase >= 1.0f) glottal_phase -= 1.0f;

        /* Rosenberg glottal pulse + frication noise */
        float glottal = 0.0f;
        if (glottal_phase < 0.40f) {
            glottal = 0.5f * (1.0f - cosf(two_pi * glottal_phase / 0.80f));
        } else if (glottal_phase < 0.56f) {
            glottal = cosf((float)M_PI * (glottal_phase - 0.40f) / 0.32f);
        }

        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        float noise = ((float)(int32_t)(rng >> 16) / 32768.0f) - 1.0f;
        float exc = voiced ? (0.85f * glottal + 0.05f * noise) : (0.45f * noise);

        /* Time-varying 2-formant vocal tract resonator (F1: 350..720 Hz, F2: 1100..2200 Hz) */
        float f1 = 420.0f + 260.0f * sinf(two_pi * 1.5f * frac);
        float f2 = 1450.0f + 650.0f * cosf(two_pi * 1.2f * frac);
        float r1 = 0.94f;
        float r2 = 0.91f;
        float a1_1 = -2.0f * r1 * cosf(two_pi * f1 / VOC_SR);
        float a2_1 = r1 * r1;
        float y1 = exc - a1_1 * f1_z1 - a2_1 * f1_z2;
        f1_z2 = f1_z1;
        f1_z1 = y1;

        float a1_2 = -2.0f * r2 * cosf(two_pi * f2 / VOC_SR);
        float a2_2 = r2 * r2;
        float y2 = y1 - a1_2 * f2_z1 - a2_2 * f2_z2;
        f2_z2 = f2_z1;
        f2_z1 = y2;

        pcm[i] = y2 * 0.22f;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    LpcVocoder *voc = (LpcVocoder *)glorp_malloc(sizeof(LpcVocoder));
    float *speech_in = (float *)glorp_malloc(TOTAL_SAMPLES * sizeof(float));
    float *synth_out = (float *)glorp_malloc(HOP_LEN * sizeof(float));
    int32_t *pcm_q = (int32_t *)glorp_malloc(HOP_LEN * sizeof(int32_t));
    LpcFrameParams *params = (LpcFrameParams *)glorp_malloc(sizeof(LpcFrameParams));

    vocoder_init(voc);
    synthesize_speech_corpus(speech_in, TOTAL_SAMPLES);

    uint64_t h = glorp_fnv1a64_init();
    const v128_t scale16 = wasm_f32x4_splat(16384.0f);

    for (int f = 0; f < NUM_FRAMES; f++) {
        const float *frame_ptr = speech_in + f * HOP_LEN;
        if (!lpc_analyze_frame(voc, frame_ptr, params)) {
            return 0xDEAD0000ULL | (uint64_t)f;
        }

        for (int m = 1; m <= LPC_ORDER; m++) {
            int32_t qk = (int32_t)(params->k[m] * 32768.0f);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)qk);
        }
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)params->pitch_lag);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(int32_t)(params->pred_gain_db * 100.0f));

        lpc_synthesize_lattice(voc, params, synth_out, HOP_LEN);

        /* Saturating float-to-int SIMD128 quantization of resynthesized speech */
        for (int i = 0; i < HOP_LEN; i += 4) {
            v128_t vf = wasm_f32x4_mul(wasm_v128_load(synth_out + i), scale16);
            v128_t vi = wasm_i32x4_trunc_sat_f32x4(vf);
            wasm_v128_store(pcm_q + i, vi);
        }
        for (int i = 0; i < HOP_LEN; i++) {
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)pcm_q[i]);
        }
    }

    return h;
}
