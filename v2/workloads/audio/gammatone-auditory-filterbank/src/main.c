#include "gammatone.h"
#include "glorp_shim.h"
#include <math.h>

#define BLOCK_SAMPLES 256
#define NUM_BLOCKS    16
#define TOTAL_SAMPLES (BLOCK_SAMPLES * NUM_BLOCKS)

static void synthesize_auditory_stimulus(int16_t *pcm, size_t n) {
    float two_pi = 2.0f * (float)M_PI;
    for (size_t i = 0; i < n; i++) {
        float t = (float)i / GT_SR;
        /* Exponential chirp from 120 Hz -> 5800 Hz + vowel-like harmonic complex + transient clicks */
        float chirp_f = 120.0f * expf(3.87f * ((float)i / (float)n));
        float chirp = 0.42f * sinf(two_pi * chirp_f * t);
        float harmonic = 0.25f * sinf(two_pi * 220.0f * t)
                       + 0.16f * sinf(two_pi * 660.0f * t)
                       + 0.10f * sinf(two_pi * 1980.0f * t);
        float click = ((i % 512) < 4) ? 0.35f : 0.0f;
        float env = 0.5f + 0.5f * sinf(two_pi * 4.5f * t);
        float s = (chirp + harmonic * env + click) * 26000.0f;
        int32_t q = (int32_t)s;
        if (q > 32767) q = 32767;
        if (q < -32768) q = -32768;
        pcm[i] = (int16_t)q;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    GammatoneBank *bank = (GammatoneBank *)glorp_malloc(sizeof(GammatoneBank));
    int16_t *pcm = (int16_t *)glorp_malloc(TOTAL_SAMPLES * sizeof(int16_t));
    int16_t *coch = (int16_t *)glorp_malloc(GT_CHANNELS * sizeof(int16_t));
    float *peaks = (float *)glorp_malloc(GT_CHANNELS * sizeof(float));

    synthesize_auditory_stimulus(pcm, TOTAL_SAMPLES);
    gammatone_init(bank, 80.0f, 8000.0f, GT_SR);

    uint64_t h = glorp_fnv1a64_init();
    for (int ch = 0; ch < GT_CHANNELS; ch++) {
        uint32_t fc_q = (uint32_t)(bank->center_freqs[ch] * 100.0f);
        h = glorp_fnv1a64_u64(h, fc_q);
    }

    for (size_t blk = 0; blk < NUM_BLOCKS; blk++) {
        gammatone_process_block(bank, pcm + blk * BLOCK_SAMPLES, BLOCK_SAMPLES, coch, peaks);
        /* Sign-extend int16_t cochleagram bins and pack via SIMD128 for hashing */
        for (int g = 0; g < GT_CHANNELS; g += 8) {
            v128_t v16 = wasm_v128_load(coch + g);
            v128_t lo32 = wasm_i32x4_extend_low_i16x8(v16);
            v128_t hi32 = wasm_i32x4_extend_high_i16x8(v16);
            int32_t buf[8];
            wasm_v128_store(buf, lo32);
            wasm_v128_store(buf + 4, hi32);
            for (int k = 0; k < 8; k++) {
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)buf[k]);
            }
        }
        for (int ch = 0; ch < GT_CHANNELS; ch++) {
            uint32_t pk_q = (uint32_t)(peaks[ch] * 65536.0f);
            h = glorp_fnv1a64_u64(h, pk_q);
        }
    }

    return h;
}
