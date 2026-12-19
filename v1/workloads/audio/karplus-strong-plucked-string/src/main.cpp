#include "karplus_strong.hpp"
#include "glorp_shim.h"

#include <math.h>
#include <stddef.h>
#include <stdint.h>

namespace {

using glorp::KarplusStrongString;

constexpr float SAMPLE_RATE = 48000.0f;
constexpr size_t POLYPHONY = 6;
constexpr size_t TOTAL_SAMPLES = 24000; // 0.5 s at 48 kHz

KarplusStrongString g_voices[POLYPHONY];
float g_mix[TOTAL_SAMPLES];

// Acoustic guitar resonant body biquad (2nd-order gentle bandpass + warmth boost)
struct BodyResonator {
    float b0 = 0.0f, b1 = 0.0f, b2 = 0.0f;
    float a1 = 0.0f, a2 = 0.0f;
    float z1 = 0.0f, z2 = 0.0f;

    void configure(float freq_hz, float q, float sample_rate) noexcept {
        const float w0 = 2.0f * static_cast<float>(M_PI) * freq_hz / sample_rate;
        const float sw = sinf(w0);
        const float cw = cosf(w0);
        const float alpha = sw / (2.0f * q);
        const float a0 = 1.0f + alpha;
        b0 = (alpha * 0.5f) / a0;
        b1 = 0.0f;
        b2 = (-alpha * 0.5f) / a0;
        a1 = (-2.0f * cw) / a0;
        a2 = (1.0f - alpha) / a0;
        z1 = 0.0f;
        z2 = 0.0f;
    }

    float process(float x) noexcept {
        const float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return 0.85f * x + 0.35f * y;
    }
};

// Verify fundamental frequency accuracy via autocorrelation period check
// and verify monotonic energy decay after excitation.
bool verify_waveguide_physics() noexcept {
    KarplusStrongString test_str;
    const float target_hz = 220.0f; // A3 -> period 218.18 samples at 48 kHz
    test_str.pluck(target_hz, SAMPLE_RATE, 0.35f, 0.997f, 0.22f, 0.7f, 0xA3220001ULL);

    constexpr int BUF_LEN = 8192;
    double early_energy = 0.0;
    double late_energy = 0.0;
    for (int i = 0; i < BUF_LEN; ++i) {
        g_mix[i] = test_str.process_sample();
        if (i < 2048) early_energy += static_cast<double>(g_mix[i]) * g_mix[i];
        if (i >= 6144) late_energy += static_cast<double>(g_mix[i]) * g_mix[i];
    }
    if (!(late_energy < early_energy && late_energy > 0.0)) return false;

    // Find autocorrelation peak in [180, 260] (covers +/-20% around 218.18)
    int best_lag = 0;
    double best_corr = -1e30;
    const int start = 2000;
    const int win = 4096;
    for (int lag = 180; lag <= 260; ++lag) {
        double corr = 0.0;
        for (int i = 0; i < win; ++i) {
            corr += static_cast<double>(g_mix[start + i]) * g_mix[start + i + lag];
        }
        if (corr > best_corr) {
            best_corr = corr;
            best_lag = lag;
        }
    }

    const float measured_hz = SAMPLE_RATE / static_cast<float>(best_lag);
    const float rel_err = fabsf(measured_hz - target_hz) / target_hz;
    if (rel_err > 0.01f) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_waveguide_physics()) {
        return 0xDEAD000200000001ULL;
    }

    for (size_t v = 0; v < POLYPHONY; ++v) {
        g_voices[v].reset();
    }
    for (size_t i = 0; i < TOTAL_SAMPLES; ++i) {
        g_mix[i] = 0.0f;
    }

    // 12-note acoustic guitar arpeggio + melody (standard tuning + harmonics)
    struct PluckEvent {
        size_t start_sample;
        size_t voice;
        float freq_hz;
        float brightness;
        float decay;
        float pick_pos;
        float hardness;
    };

    const PluckEvent events[12] = {
        {    0, 0,  82.41f, 0.32f, 0.9975f, 0.18f, 0.65f}, // E2
        { 1800, 1, 123.47f, 0.36f, 0.9970f, 0.21f, 0.72f}, // B2
        { 3600, 2, 164.81f, 0.38f, 0.9968f, 0.24f, 0.75f}, // E3
        { 5400, 3, 207.65f, 0.40f, 0.9965f, 0.26f, 0.78f}, // G#3
        { 7200, 4, 246.94f, 0.42f, 0.9962f, 0.29f, 0.80f}, // B3
        { 9000, 5, 329.63f, 0.45f, 0.9960f, 0.32f, 0.85f}, // E4
        {11400, 0, 110.00f, 0.34f, 0.9972f, 0.15f, 0.68f}, // A2
        {13200, 1, 164.81f, 0.38f, 0.9968f, 0.22f, 0.74f}, // E3
        {15000, 2, 220.00f, 0.41f, 0.9964f, 0.27f, 0.79f}, // A3
        {16800, 3, 277.18f, 0.43f, 0.9961f, 0.31f, 0.82f}, // C#4
        {18600, 4, 329.63f, 0.46f, 0.9958f, 0.35f, 0.86f}, // E4
        {20400, 5, 440.00f, 0.48f, 0.9955f, 0.40f, 0.90f}, // A4
    };

    BodyResonator body;
    body.configure(195.0f, 2.2f, SAMPLE_RATE);

    size_t next_ev = 0;
    uint64_t checksum = glorp_fnv1a64_init();

    for (size_t i = 0; i < TOTAL_SAMPLES; ++i) {
        while (next_ev < 12 && events[next_ev].start_sample == i) {
            const auto& ev = events[next_ev];
            g_voices[ev.voice].pluck(
                ev.freq_hz,
                SAMPLE_RATE,
                ev.brightness,
                ev.decay,
                ev.pick_pos,
                ev.hardness,
                0x4B535F504C55434BULL + static_cast<uint64_t>(next_ev) * 977ULL
            );
            ++next_ev;
        }

        float sum = 0.0f;
        for (size_t v = 0; v < POLYPHONY; ++v) {
            sum += g_voices[v].process_sample();
        }
        const float out = body.process(sum * 0.25f);
        g_mix[i] = out;

        // Quantize to 24-bit integer PCM for stable cross-engine checksum
        const int32_t q = static_cast<int32_t>(out * 8388607.0f);
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(static_cast<uint32_t>(q)));
    }

    return checksum;
}
