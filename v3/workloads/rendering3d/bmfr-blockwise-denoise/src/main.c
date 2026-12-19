#include "bmfr.h"
#include "xxhash.h"

#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

static inline uint8_t to_u8(float x) {
    float s = x * 255.0f;
    if (s <= 0.0f) return 0;
    if (s >= 255.0f) return 255;
    return (uint8_t)(s + 0.5f);
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    BmfrFrame *frame = generate_cornell_gbuffer(BMFR_W, BMFR_H, 0x4b4d46520001ULL);

    /* Two overlapping 32x32 block passes (Koskela BMFR jittered block blending) */
    bmfr_denoise_frame(frame, 0, 0, 1.0f);
    bmfr_denoise_frame(frame, 16, 16, 1.0f);

    float noisy_mse = 0.0f, denoised_mse = 0.0f;
    bmfr_finalize_frame(frame, &noisy_mse, &denoised_mse);

    /* Verify genuine Monte Carlo noise reduction */
    if (isnan(noisy_mse) || isnan(denoised_mse) || denoised_mse >= noisy_mse * 0.5f) {
        __builtin_trap();
    }

    size_t n_pix = (size_t)BMFR_W * (size_t)BMFR_H;
    uint8_t *rgba = (uint8_t *)glorp_malloc(n_pix * 4);
    for (size_t i = 0; i < n_pix; i++) {
        rgba[i * 4 + 0] = to_u8(frame->out_r[i]);
        rgba[i * 4 + 1] = to_u8(frame->out_g[i]);
        rgba[i * 4 + 2] = to_u8(frame->out_b[i]);
        rgba[i * 4 + 3] = 255;
    }

    int qoi_len = 0;
    qoi_desc desc = {
        .width = BMFR_W,
        .height = BMFR_H,
        .channels = 4,
        .colorspace = QOI_SRGB
    };
    void *qoi_bytes = qoi_encode(rgba, &desc, &qoi_len);
    if (!qoi_bytes || qoi_len <= 0) {
        __builtin_trap();
    }

    uint64_t h = XXH64(qoi_bytes, (size_t)qoi_len, (uint64_t)(uint32_t)bmfr_extconst_salt());
    uint64_t meta_words[3] = {
        (uint64_t)qoi_len,
        (uint64_t)(int64_t)(denoised_mse * 1000000.0f + 0.5f),
        (uint64_t)bmfr_block_pixels()
    };
    return XXH64(meta_words, sizeof(meta_words), h);
}
