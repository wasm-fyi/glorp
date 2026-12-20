#include "fdn.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

#define SAMPLE_RATE 48000.0f
#define TOTAL_FRAMES 4096

static inline int16_t clamp_pcm16(float x) {
    float s = x * 16384.0f;
    if (s > 32767.0f) s = 32767.0f;
    if (s < -32768.0f) s = -32768.0f;
    return (int16_t)(int32_t)s;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    FdnReverb *fdn = (FdnReverb *)glorp_malloc(sizeof(FdnReverb));
    int16_t *stereo_pcm = (int16_t *)glorp_malloc(sizeof(int16_t) * TOTAL_FRAMES * 2);
    int16_t *tail_snap = (int16_t *)glorp_malloc(sizeof(int16_t) * 512);

    fdn_init(fdn, SAMPLE_RATE, 2.4f, 4800.0f);

    uint64_t rng = 0x7D4F3B2A19E8C7D6ULL;
    for (size_t i = 0; i < TOTAL_FRAMES; ++i) {
        float t = (float)i / SAMPLE_RATE;
        float dry_l = 0.0f;
        float dry_r = 0.0f;

        /* 4 percussive & harmonic acoustic bursts over the first 2500 frames, then decay tail */
        if (i < 2500) {
            size_t burst_idx = i % 625;
            float env = expf(-(float)burst_idx / 110.0f);
            float f_base = 220.0f + 110.0f * (float)(i / 625);
            float tone = sinf(2.0f * (float)M_PI * f_base * t) +
                         0.5f * sinf(2.0f * (float)M_PI * f_base * 1.5f * t);
            float noise = ((float)(uint32_t)(glorp_splitmix64(&rng) >> 40) / 16777216.0f) * 2.0f - 1.0f;
            float transient = (burst_idx < 12) ? noise * 0.6f : noise * 0.04f;
            float sig = env * (0.55f * tone + transient);
            float pan = (i / 625) & 1 ? 0.72f : 0.28f;
            dry_l = sig * (1.0f - pan);
            dry_r = sig * pan;
        }

        float out_l = 0.0f;
        float out_r = 0.0f;
        fdn_process_stereo(fdn, dry_l, dry_r, &out_l, &out_r);

        stereo_pcm[i * 2] = clamp_pcm16(out_l);
        stereo_pcm[i * 2 + 1] = clamp_pcm16(out_r);
    }

    /* Copy decay tail window via bulk-memory memcpy */
    memcpy(tail_snap, &stereo_pcm[TOTAL_FRAMES * 2 - 512], sizeof(int16_t) * 512);

    uint64_t h1 = XXH64(stereo_pcm, sizeof(int16_t) * TOTAL_FRAMES * 2, 0x123456789ABCDEF0ULL);
    return XXH64(tail_snap, sizeof(int16_t) * 512, h1);
}
