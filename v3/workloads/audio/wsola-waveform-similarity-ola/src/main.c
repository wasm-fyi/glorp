#include "wsola.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t IN_LEN = 12288;
    const int32_t OUT_CAP = 20480;
    const double FS = 48000.0;

    float *in_buf = (float *)glorp_malloc(sizeof(float) * IN_LEN);
    float *out_buf = (float *)glorp_malloc(sizeof(float) * OUT_CAP);

    /* Synthesize polyphonic vibrato speech + harmonic chord */
    for (int32_t i = 0; i < IN_LEN; ++i) {
        double t = (double)i / FS;
        double f0 = 196.0 * (1.0 + 0.015 * sin(2.0 * M_PI * 5.2 * t));
        double v1 = 0.45 * sin(2.0 * M_PI * f0 * t);
        double v2 = 0.30 * sin(2.0 * M_PI * (f0 * 1.5) * t + 0.4);
        double v3 = 0.22 * sin(2.0 * M_PI * (f0 * 2.5) * t + 0.8);
        double v4 = 0.14 * sin(2.0 * M_PI * 659.25 * t);
        double env = 0.5 + 0.5 * sin(2.0 * M_PI * 3.0 * t);
        in_buf[i] = (float)(env * (v1 + v2 + v3 + v4));
    }

    const float alphas[2] = { 0.72f, 1.42f };
    uint64_t h = glorp_fnv1a64_init();

    for (int k = 0; k < 2; ++k) {
        uint64_t splice_h = 0;
        int32_t out_len = run_wsola(in_buf, IN_LEN, out_buf, OUT_CAP, alphas[k], &splice_h);
        uint64_t audio_h = XXH64(out_buf, (size_t)out_len * sizeof(float), (uint64_t)(0x57534F4CULL + k));
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)out_len);
        h = glorp_fnv1a64_u64(h, splice_h);
        h = glorp_fnv1a64_u64(h, audio_h);
    }

    glorp_free(out_buf);
    glorp_free(in_buf);
    return h;
}
