#include "flanger.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

#define BLOCK_FRAMES 4096u

static int verify_fractional_delay(void) {
    float *ring = (float *)glorp_calloc(DELAY_BUF_SIZE, sizeof(float));
    if (!ring) return 0;

    /* Feed a smooth 400 Hz cosine at 48 kHz and verify fractional delay of 10.37 samples */
    double w = 2.0 * M_PI * 400.0 / 48000.0;
    uint32_t wp = 0;
    for (uint32_t n = 0; n < 512u; n++) {
        ring[wp] = (float)cos(w * (double)n);
        if (n >= 128u) {
            float y_lin = delay_read_linear(ring, wp, 10.37f);
            float y_cub = delay_read_hermite(ring, wp, 10.37f);
            float exact = (float)cos(w * ((double)n - 10.37));
            if (fabsf(y_lin - exact) > 5e-3f) return 0;
            if (fabsf(y_cub - exact) > 5e-4f) return 0;
        }
        wp = (wp + 1u) & DELAY_BUF_MASK;
    }
    return 1;
}

static void synth_guitar_strum(float *in_l, float *in_r, size_t n, uint32_t seed, float fs) {
    /* Plucked Karplus-like multi-string harmonic strum */
    const float freqs[6] = { 110.0f, 146.83f, 196.0f, 246.94f, 329.63f, 440.0f };
    for (size_t i = 0; i < n; i++) {
        double t = (double)i / (double)fs;
        float l = 0.0f;
        float r = 0.0f;
        for (uint32_t s = 0; s < 6u; s++) {
            double onset = 0.008 * (double)s;
            if (t < onset) continue;
            double dt = t - onset;
            float env = (float)exp(-3.5 * dt);
            float f = freqs[s] * (1.0f + 0.02f * (float)seed);
            float sig = 0.0f;
            for (uint32_t h = 1u; h <= 4u; h++) {
                sig += (float)sin(2.0 * M_PI * (double)(f * (float)h) * dt) / (float)(h * h);
            }
            sig *= 0.25f * env;
            float pan = (float)s / 5.0f;
            l += sig * (1.0f - 0.5f * pan);
            r += sig * (0.5f + 0.5f * pan);
        }
        in_l[i] = l;
        in_r[i] = r;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_fractional_delay()) {
        return 0xDEAD0001ULL;
    }

    float *in_l = (float *)glorp_malloc(BLOCK_FRAMES * sizeof(float));
    float *in_r = (float *)glorp_malloc(BLOCK_FRAMES * sizeof(float));
    float *out_l = (float *)glorp_malloc(BLOCK_FRAMES * sizeof(float));
    float *out_r = (float *)glorp_malloc(BLOCK_FRAMES * sizeof(float));
    int32_t *q_pcm = (int32_t *)glorp_malloc(2u * BLOCK_FRAMES * sizeof(int32_t));
    if (!in_l || !in_r || !out_l || !out_r || !q_pcm) {
        return 0xDEAD0002ULL;
    }

    const FlangerParams presets[4] = {
        { 48000.0f,  0.65f,  4.20f, 0.42f,  0.72f, 0.55f, 0.25f, LFO_TRIANGLE, INTERP_LINEAR },
        { 48000.0f,  0.40f,  2.80f, 1.35f, -0.78f, 0.60f, 0.50f, LFO_SINE,     INTERP_HERMITE },
        { 48000.0f, 11.00f,  8.50f, 0.85f,  0.18f, 0.50f, 0.25f, LFO_SINE,     INTERP_LINEAR },
        { 44100.0f,  1.20f,  6.00f, 2.60f,  0.84f, 0.70f, 0.33f, LFO_TRIANGLE, INTERP_HERMITE },
    };

    uint64_t acc = 14695981039346656037ULL;
    for (uint32_t p = 0; p < 4u; p++) {
        StereoFlanger fl;
        if (flanger_init(&fl, &presets[p]) != 0) {
            return 0xDEAD0003ULL;
        }
        synth_guitar_strum(in_l, in_r, BLOCK_FRAMES, p, presets[p].sample_rate);
        flanger_process_block(&fl, in_l, in_r, out_l, out_r, BLOCK_FRAMES);

        for (size_t i = 0; i < BLOCK_FRAMES; i++) {
            q_pcm[2u * i]      = (int32_t)(out_l[i] * 8388608.0f);
            q_pcm[2u * i + 1u] = (int32_t)(out_r[i] * 8388608.0f);
        }
        uint64_t h = XXH64(q_pcm, 2u * BLOCK_FRAMES * sizeof(int32_t), 0x517CC1B727220A95ULL ^ p);
        acc = XXH64(&h, sizeof(h), acc);
    }

    return acc;
}
