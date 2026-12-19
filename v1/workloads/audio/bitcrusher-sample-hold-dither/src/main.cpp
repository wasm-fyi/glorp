#include "bitcrusher.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static constexpr size_t NUM_SAMPLES = 8192;

static bool verify_dither_and_hold() {
    // 1. Check TPDF zero mean and ~1/6 variance over 8192 draws
    XorshiftDither d;
    d.reset(0x123456789ABCDEF1ULL);
    double sum = 0.0;
    double sum2 = 0.0;
    constexpr int N = 8192;
    for (int i = 0; i < N; i++) {
        float v = d.sample(DitherMode::Tpdf);
        if (v < -1.0f || v > 1.0f) return false;
        sum += static_cast<double>(v);
        sum2 += static_cast<double>(v) * static_cast<double>(v);
    }
    double mean = sum / N;
    double var = sum2 / N - mean * mean;
    if (fabs(mean) > 0.03) return false;
    if (fabs(var - (1.0 / 6.0)) > 0.025) return false;

    // 2. Check integer sample-and-hold factor=4 produces 4-sample flat plateaus
    BitcrusherChannel ch;
    BitcrusherConfig cfg{16.0f, 4.0f, 1.0f, 0.0f, 1.0f, DitherMode::None};
    ch.init(cfg, 42);
    ch.hold_phase = 3.0f; // latch on sample 0, hold 1,2,3
    float prev = 0.0f;
    for (int i = 0; i < 64; i++) {
        float x = sinf(0.17f * static_cast<float>(i)) * 0.5f;
        float y = ch.process_sample(x);
        if ((i & 3) == 0) {
            prev = y;
        } else {
            if (y != prev) return false;
        }
    }
    return true;
}

static void synth_audio_signal(float* buf, size_t n, uint32_t variant) {
    const float fs = 48000.0f;
    float f0 = 82.41f * (1.0f + 0.15f * static_cast<float>(variant));
    for (size_t i = 0; i < n; i++) {
        float t = static_cast<float>(i) / fs;
        // Exponential chirp + decaying low-level tail to stress quiet dither floor
        float env = expf(-6.5f * t);
        float sweep_f = f0 * (1.0f + 5.0f * t);
        float s = 0.55f * sinf(2.0f * static_cast<float>(M_PI) * sweep_f * t)
                + 0.25f * sinf(2.0f * static_cast<float>(M_PI) * (f0 * 2.01f) * t)
                + 0.12f * cosf(2.0f * static_cast<float>(M_PI) * (f0 * 3.0f) * t);
        buf[i] = s * env + 0.004f * sinf(2.0f * static_cast<float>(M_PI) * 997.0f * t);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_dither_and_hold()) {
        return 0xDEAD0001ULL;
    }

    float* in_l = static_cast<float*>(glorp_malloc(NUM_SAMPLES * sizeof(float)));
    float* in_r = static_cast<float*>(glorp_malloc(NUM_SAMPLES * sizeof(float)));
    float* out_l = static_cast<float*>(glorp_malloc(NUM_SAMPLES * sizeof(float)));
    float* out_r = static_cast<float*>(glorp_malloc(NUM_SAMPLES * sizeof(float)));
    int32_t* q_interleaved = static_cast<int32_t*>(glorp_malloc(2 * NUM_SAMPLES * sizeof(int32_t)));
    if (!in_l || !in_r || !out_l || !out_r || !q_interleaved) {
        return 0xDEAD0002ULL;
    }

    const BitcrusherConfig presets[5] = {
        { 8.0f,  4.0f, 1.2f, 0.35f, 1.0f,  DitherMode::HighPassTpdf },
        { 4.0f, 11.5f, 1.8f, 0.00f, 0.90f, DitherMode::Tpdf },
        {12.0f,  1.0f, 1.0f, 0.65f, 1.0f,  DitherMode::Tpdf },
        { 3.5f,  6.25f,2.4f, 0.50f, 0.85f, DitherMode::Rpdf },
        { 6.0f,  2.5f, 1.0f, 0.00f, 1.0f,  DitherMode::None },
    };

    uint64_t acc = 14695981039346656037ULL;
    BitcrusherChannel ch_l{};
    BitcrusherChannel ch_r{};

    for (uint32_t p = 0; p < 5; p++) {
        synth_audio_signal(in_l, NUM_SAMPLES, p);
        synth_audio_signal(in_r, NUM_SAMPLES, p + 3);

        ch_l.init(presets[p], 0xA5A50001ULL + p * 17ULL);
        ch_r.init(presets[p], 0x5A5A0002ULL + p * 31ULL);

        ch_l.process_block(in_l, out_l, NUM_SAMPLES);
        ch_r.process_block(in_r, out_r, NUM_SAMPLES);

        for (size_t i = 0; i < NUM_SAMPLES; i++) {
            q_interleaved[2 * i]     = static_cast<int32_t>(out_l[i] * 8388608.0f);
            q_interleaved[2 * i + 1] = static_cast<int32_t>(out_r[i] * 8388608.0f);
        }
        uint64_t block_hash = XXH64(q_interleaved, 2 * NUM_SAMPLES * sizeof(int32_t), 0x9E3779B97F4A7C15ULL ^ p);
        acc = XXH64(&block_hash, sizeof(block_hash), acc);
    }

    return acc;
}
