#include "wdf_triode.hpp"
#include "glorp_shim.h"
#include "kiss_fftr.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline uint64_t f64_bits(double x) {
    uint64_t u = 0;
    __builtin_memcpy(&u, &x, sizeof(u));
    return u;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const int FS = 48000;
    const int N_SAMPLES = 4096;
    const double drive_levels[3] = { 1.2, 4.5, 11.0 };

    float *input_buf = (float *)glorp_malloc(sizeof(float) * N_SAMPLES);
    float *output_buf = (float *)glorp_malloc(sizeof(float) * N_SAMPLES);
    kiss_fft_cpx *fft_out = (kiss_fft_cpx *)glorp_malloc(sizeof(kiss_fft_cpx) * (N_SAMPLES / 2 + 1));
    kiss_fftr_cfg fft_cfg = kiss_fftr_alloc(N_SAMPLES, 0, nullptr, nullptr);

    /* Synthesize rich harmonic guitar chord + two-tone IMD test signal */
    for (int i = 0; i < N_SAMPLES; ++i) {
        double t = (double)i / (double)FS;
        double env = 0.25 + 0.75 * exp(-t * 4.5);
        double f1 = sin(2.0 * M_PI * 220.0 * t);
        double f2 = 0.65 * sin(2.0 * M_PI * 329.63 * t + 0.3);
        double f3 = 0.45 * sin(2.0 * M_PI * 440.0 * t + 0.9);
        double f4 = 0.25 * sin(2.0 * M_PI * 1975.0 * t);
        input_buf[i] = (float)(env * (f1 + f2 + f3 + f4) * 0.55);
    }

    uint64_t acc_hash = glorp_fnv1a64_init();

    for (int d = 0; d < 3; ++d) {
        wdf::TriodeStageState st;
        wdf::Oversampler4x os;
        wdf::init_triode_stage(st, (double)(FS * 4), drive_levels[d]);
        wdf::init_oversampler(os);

        for (int i = 0; i < N_SAMPLES; ++i) {
            float up4[4];
            float out4[4];
            wdf::upsample_4x(os, input_buf[i] * (float)drive_levels[d], up4);
            for (int k = 0; k < 4; ++k) {
                out4[k] = (float)wdf::process_triode_sample(st, (double)up4[k]);
            }
            output_buf[i] = wdf::downsample_4x_relaxed(os, out4);
        }

        /* Run KissFFT real FFT to verify asymmetric even/odd harmonic generation */
        kiss_fftr(fft_cfg, output_buf, fft_out);

        double h2_energy = 0.0;
        double h3_energy = 0.0;
        for (int b = 1; b < N_SAMPLES / 2; ++b) {
            double mag2 = (double)fft_out[b].r * fft_out[b].r + (double)fft_out[b].i * fft_out[b].i;
            if (b >= 36 && b <= 40) h2_energy += mag2;
            if (b >= 54 && b <= 58) h3_energy += mag2;
        }

        uint64_t buf_hash = XXH64(output_buf, sizeof(float) * N_SAMPLES, (uint64_t)(0x12A70001ULL + d));
        acc_hash = glorp_fnv1a64_u64(acc_hash, buf_hash);
        acc_hash = glorp_fnv1a64_u64(acc_hash, st.newton_iters_total);
        acc_hash = glorp_fnv1a64_u64(acc_hash, st.grid_clip_events);
        acc_hash = glorp_fnv1a64_u64(acc_hash, f64_bits(h2_energy + h3_energy));
    }

    kiss_fftr_free(fft_cfg);
    glorp_free(fft_out);
    glorp_free(output_buf);
    glorp_free(input_buf);
    return acc_hash;
}
