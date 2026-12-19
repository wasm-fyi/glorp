#include "alac.hpp"
#include "glorp_shim.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <math.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static void synth_stereo_pcm(int32_t *left, int32_t *right, int nsamples, int frame_idx) {
    uint64_t rng = 0xA1AC2026ULL ^ ((uint64_t)frame_idx * 0x9E3779B97F4A7C15ULL);
    if (frame_idx == 5 || frame_idx == 12) {
        /* Silence + sparse impulse frame to exercise ALAC zero-run RLE mode */
        for (int i = 0; i < nsamples; i++) {
            left[i] = 0;
            right[i] = 0;
        }
        left[200] = 412;
        right[200] = 408;
        return;
    }

    float f1 = 220.0f + 55.0f * (float)(frame_idx % 4);
    float f2 = f1 * 1.5f;
    for (int i = 0; i < nsamples; i++) {
        float t = (float)i / 44100.0f;
        float base = 0.55f * sinf(6.2831853f * f1 * t)
                   + 0.28f * sinf(6.2831853f * f2 * t + 0.4f)
                   + 0.12f * cosf(6.2831853f * 1320.0f * t);
        float side = 0.14f * sinf(6.2831853f * 310.0f * t)
                   + 0.03f * ((float)(int32_t)(glorp_splitmix64(&rng) >> 48) / 32768.0f - 0.5f);
        int32_t l = (int32_t)(base * 18000.0f + side * 6000.0f);
        int32_t r = (int32_t)(base * 17200.0f - side * 5400.0f);
        if (l > 32767) l = 32767;
        if (l < -32768) l = -32768;
        if (r > 32767) r = 32767;
        if (r < -32768) r = -32768;
        left[i] = l;
        right[i] = r;
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    alac_mm_reset();

    int32_t *left = (int32_t *)glorp_malloc(sizeof(int32_t) * ALAC_FRAME_SAMPLES);
    int32_t *right = (int32_t *)glorp_malloc(sizeof(int32_t) * ALAC_FRAME_SAMPLES);
    int32_t *dec_left = (int32_t *)glorp_malloc(sizeof(int32_t) * ALAC_FRAME_SAMPLES);
    int32_t *dec_right = (int32_t *)glorp_malloc(sizeof(int32_t) * ALAC_FRAME_SAMPLES);
    uint8_t *bs_buf = (uint8_t *)glorp_malloc(8192);
    uint8_t *rx_buf = (uint8_t *)glorp_malloc(8192);

    uint64_t digest = glorp_fnv1a64_init();
    uint64_t mismatches = 0;

    for (int f = 0; f < ALAC_NUM_FRAMES; f++) {
        synth_stereo_pcm(left, right, ALAC_FRAME_SAMPLES, f);

        float diff_e = alac_score_frame_energy_simd(left, right, ALAC_FRAME_SAMPLES);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(diff_e * 1000.0f));

        AlacHeader hdr{};
        size_t enc_bytes = 0;
        alac_encode_stereo_frame(left, right, ALAC_FRAME_SAMPLES, hdr, bs_buf, 8192, enc_bytes);

        /* Store compressed ALAC frame into isolated Wasm 3.0 Memory 1 ($bs_mem) */
        alac_mm_store_frame((uint64_t)f, (uint64_t)(uintptr_t)bs_buf, (uint64_t)enc_bytes);

        /* Fetch back from Memory 1 & run bit-accurate ALAC decoder */
        alac_mm_load_frame((uint64_t)f, (uint64_t)(uintptr_t)rx_buf, (uint64_t)enc_bytes);
        alac_decode_stereo_frame(hdr, rx_buf, enc_bytes, dec_left, dec_right, ALAC_FRAME_SAMPLES);

        for (int i = 0; i < ALAC_FRAME_SAMPLES; i++) {
            if (dec_left[i] != left[i] || dec_right[i] != right[i]) {
                mismatches++;
            }
        }

        uint64_t h_bs = XXH64(rx_buf, enc_bytes, (uint64_t)f);
        digest = glorp_fnv1a64_u64(digest, h_bs);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)hdr.payload_bits);
    }

    if (mismatches != 0) {
        return 0xDEAD0000ULL | mismatches;
    }
    digest = glorp_fnv1a64_u64(digest, alac_mm_total_bytes());
    return digest;
}
