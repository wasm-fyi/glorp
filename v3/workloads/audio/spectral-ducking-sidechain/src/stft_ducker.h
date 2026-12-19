#ifndef STFT_DUCKER_H
#define STFT_DUCKER_H

#include <stdint.h>

#define DUCK_FFT_N    1024
#define DUCK_HALF_N   512
#define DUCK_HOP_N    256
#define DUCK_FRAMES   48
#define DUCK_SR       44100.0f
#define DUCK_SAMPLES  ((DUCK_FRAMES - 1) * DUCK_HOP_N + DUCK_FFT_N)

typedef struct {
    uint64_t checksum;
    float ducked_formant_ratio;
    float silent_pass_ratio;
    uint32_t attenuated_bins;
} DuckStats;

DuckStats run_spectral_ducking_suite(void);

#endif
