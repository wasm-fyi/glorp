#include "vocoder.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

constexpr float SAMPLE_RATE = 48000.0f;
constexpr size_t TOTAL_SAMPLES = 4096;

static inline int16_t clamp_pcm16(float x) {
    float s = x * 16384.0f;
    if (s > 32767.0f) s = 32767.0f;
    if (s < -32768.0f) s = -32768.0f;
    return static_cast<int16_t>(static_cast<int32_t>(s));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    BarkVocoder *voc = static_cast<BarkVocoder *>(glorp_malloc(sizeof(BarkVocoder)));
    SpeechAndSynthSource *src = static_cast<SpeechAndSynthSource *>(glorp_malloc(sizeof(SpeechAndSynthSource)));
    int16_t *pcm = static_cast<int16_t *>(glorp_malloc(sizeof(int16_t) * (TOTAL_SAMPLES + NUM_BANDS)));

    voc->init(SAMPLE_RATE);
    src->init(0x560C0DE412345678ULL);

    for (size_t i = 0; i < TOTAL_SAMPLES; ++i) {
        float mod_s = 0.0f;
        float car_s = 0.0f;
        src->next_pair(i, SAMPLE_RATE, &mod_s, &car_s);
        float out_s = voc->process_sample(mod_s, car_s);
        pcm[i] = clamp_pcm16(out_s);
    }

    // Also include quantized final 32-band envelope levels (sign-extended int32 -> int16)
    for (size_t b = 0; b < NUM_BANDS; ++b) {
        int32_t q = static_cast<int32_t>(voc->env_sq[b] * 65536.0f);
        if (q > 32767) q = 32767;
        pcm[TOTAL_SAMPLES + b] = static_cast<int16_t>(q);
    }

    return XXH64(pcm, sizeof(int16_t) * (TOTAL_SAMPLES + NUM_BANDS), 0x9e3779b97f4a7c15ULL);
}
