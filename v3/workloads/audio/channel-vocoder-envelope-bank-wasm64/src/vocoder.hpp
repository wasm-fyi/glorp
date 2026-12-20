#ifndef GLORP_VOCODER_HPP
#define GLORP_VOCODER_HPP

#include <stdint.h>
#include <stddef.h>

constexpr size_t NUM_BANDS = 32;
constexpr size_t SIMD_GROUPS = NUM_BANDS / 4; // 8 groups of 4 bands

/// 32-band Bark-spaced modulator/carrier channel vocoder.
/// Each band uses a paired 4th-order bandpass filter (2 cascaded 2nd-order biquads)
/// for both modulator and carrier, plus RMS envelope extraction with attack/release
/// smoothing and SIMD128 4-band-at-a-time processing.
struct BarkVocoder {
    // Biquad bandpass coefficients (SoA across 32 Bark bands, aligned for v128 loads)
    alignas(16) float b0[NUM_BANDS];
    alignas(16) float b2[NUM_BANDS]; // b1 == 0 for constant-skirt-gain BPF
    alignas(16) float a1[NUM_BANDS];
    alignas(16) float a2[NUM_BANDS];

    // Modulator 4th-order filter state (stage 1 and stage 2)
    alignas(16) float mod_s1a[NUM_BANDS];
    alignas(16) float mod_s2a[NUM_BANDS];
    alignas(16) float mod_s1b[NUM_BANDS];
    alignas(16) float mod_s2b[NUM_BANDS];

    // Carrier 4th-order filter state (stage 1 and stage 2)
    alignas(16) float car_s1a[NUM_BANDS];
    alignas(16) float car_s2a[NUM_BANDS];
    alignas(16) float car_s1b[NUM_BANDS];
    alignas(16) float car_s2b[NUM_BANDS];

    // Squared RMS envelope state & attack/release coefficients per band
    alignas(16) float env_sq[NUM_BANDS];
    alignas(16) float attack[NUM_BANDS];
    alignas(16) float release[NUM_BANDS];
    alignas(16) float band_gain[NUM_BANDS];

    void init(float sample_rate);
    float process_sample(float mod_sample, float car_sample);
};

struct SpeechAndSynthSource {
    float mod_f0_ph;
    float car_ph[4];
    uint64_t rng;

    void init(uint64_t seed);
    void next_pair(size_t idx, float sample_rate, float *out_mod, float *out_car);
};

#endif
