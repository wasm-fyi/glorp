#include "glorp_shim.h"
#include "mfcc.hpp"
#include <math.h>
#include <stdint.h>

static constexpr int PCM_SAMPLES = 6400; // 400ms @ 16kHz -> 37 frames
static constexpr int MAX_FRAMES = (PCM_SAMPLES - mfcc::N_FFT) / mfcc::HOP_LEN + 1;

static float g_pcm[PCM_SAMPLES];
static float g_mfcc_seq[MAX_FRAMES * mfcc::N_MFCC];
static float g_delta_seq[MAX_FRAMES * mfcc::N_MFCC];
static float g_ddelta_seq[MAX_FRAMES * mfcc::N_MFCC];

struct BiquadResonator {
    float b0, a1, a2;
    float y1, y2;

    void configure(float sr, float freq, float bw) {
        float r = expf(-(float)M_PI * bw / sr);
        float w = 2.0f * (float)M_PI * freq / sr;
        a1 = -2.0f * r * cosf(w);
        a2 = r * r;
        b0 = 1.0f - r;
        y1 = 0.0f;
        y2 = 0.0f;
    }

    float step(float x) {
        float y = b0 * x - a1 * y1 - a2 * y2;
        y2 = y1;
        y1 = y;
        return y;
    }
};

static void synthesize_speech_corpus(uint64_t seed) {
    // Formant targets for 4 vowel segments: /a/, /i/, /u/, /e/
    const float f1_tbl[4] = {730.0f, 270.0f, 300.0f, 530.0f};
    const float f2_tbl[4] = {1090.0f, 2290.0f, 870.0f, 1840.0f};
    const float f3_tbl[4] = {2440.0f, 3010.0f, 2240.0f, 2480.0f};

    BiquadResonator r1{}, r2{}, r3{};
    uint64_t rng = seed;
    float f0_phase = 0.0f;
    int seg_len = PCM_SAMPLES / 4;

    for (int i = 0; i < PCM_SAMPLES; ++i) {
        int seg = i / seg_len;
        if (seg > 3) seg = 3;
        if (i % seg_len == 0) {
            r1.configure(16000.0f, f1_tbl[seg], 70.0f);
            r2.configure(16000.0f, f2_tbl[seg], 95.0f);
            r3.configure(16000.0f, f3_tbl[seg], 130.0f);
        }

        float pitch = 125.0f + 25.0f * sinf(2.0f * (float)M_PI * (float)i / (float)PCM_SAMPLES);
        f0_phase += pitch / 16000.0f;
        if (f0_phase >= 1.0f) f0_phase -= 1.0f;

        // Glottal pulse train + subtle aspiration noise
        float pulse = (f0_phase < 0.08f) ? (1.0f - f0_phase / 0.08f) : -0.05f;
        float noise = ((float)((int32_t)(glorp_splitmix64(&rng) >> 40) - 8388608) / 8388608.0f) * 0.04f;
        float src = pulse + noise;

        float v = 0.55f * r1.step(src) + 0.30f * r2.step(src) + 0.15f * r3.step(src);
        g_pcm[i] = v;
    }
}

static uint64_t verify_kat(mfcc::Extractor *ext) {
    // Pure 1000 Hz tone must peak in Mel band covering 1000 Hz (around band 10..12)
    float tone[mfcc::N_FFT];
    for (int n = 0; n < mfcc::N_FFT; ++n) {
        tone[n] = 0.5f * sinf(2.0f * (float)M_PI * 1000.0f * (float)n / 16000.0f);
    }
    float out[mfcc::N_MFCC];
    mfcc::extract_frame(ext, tone, 0.0f, out);

    int peak_mel = 0;
    float peak_val = -1e9f;
    for (int m = 0; m < mfcc::N_MELS; ++m) {
        if (ext->mel_energies[m] > peak_val) {
            peak_val = ext->mel_energies[m];
            peak_mel = m;
        }
    }
    if (peak_mel < 8 || peak_mel > 14) {
        return 0xDEAD0001ULL;
    }

    // Verify all MFCC coefficients are finite
    for (int c = 0; c < mfcc::N_MFCC; ++c) {
        if (!isfinite(out[c])) return 0xDEAD0002ULL;
    }
    return 0;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    mfcc::Extractor ext;
    mfcc::init_extractor(&ext, 16000.0f, 20.0f, 8000.0f);

    uint64_t kat_err = verify_kat(&ext);
    if (kat_err != 0) return kat_err;

    uint64_t h = glorp_fnv1a64_init();

    for (int pass = 0; pass < 3; ++pass) {
        synthesize_speech_corpus(0x9e3779b97f4a7c15ULL ^ (uint64_t)pass * 0x10001ULL);

        for (int f = 0; f < MAX_FRAMES; ++f) {
            int off = f * mfcc::HOP_LEN;
            float prev = (off > 0) ? g_pcm[off - 1] : 0.0f;
            mfcc::extract_frame(&ext, &g_pcm[off], prev, &g_mfcc_seq[f * mfcc::N_MFCC]);
        }

        mfcc::compute_deltas(g_mfcc_seq, MAX_FRAMES, mfcc::N_MFCC, 2, g_delta_seq);
        mfcc::compute_deltas(g_delta_seq, MAX_FRAMES, mfcc::N_MFCC, 2, g_ddelta_seq);
        mfcc::apply_cmvn(g_mfcc_seq, MAX_FRAMES, mfcc::N_MFCC);

        for (int i = 0; i < MAX_FRAMES * mfcc::N_MFCC; ++i) {
            int32_t q_m = (int32_t)floorf(g_mfcc_seq[i] * 1024.0f + 0.5f);
            int32_t q_d = (int32_t)floorf(g_delta_seq[i] * 1024.0f + 0.5f);
            int32_t q_dd = (int32_t)floorf(g_ddelta_seq[i] * 1024.0f + 0.5f);
            uint64_t packed = ((uint64_t)(uint32_t)q_m << 32) ^ ((uint64_t)(uint32_t)q_d << 16) ^ (uint64_t)(uint32_t)q_dd;
            h = glorp_fnv1a64_u64(h, packed);
        }
    }

    return h;
}
