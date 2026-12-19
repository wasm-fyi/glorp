#include "glorp_shim.h"
#include "vqm.h"
#include "xxhash.h"
#include <math.h>

/*
 * Synthesizes 8 video frames:
 *   Frames 0..3: Clean smooth 10-bit-dithered sky gradient + textured mountain ridge
 *   Frames 4..7: Low-bitrate 8-bit compressed segment exhibiting severe contour banding
 *                and 8x8 macroblock boundary artifacts.
 */
static void synth_video_frame(int frame_idx, uint8_t *dst) {
    uint64_t rng = 0x56514d3842414e44ULL ^ ((uint64_t)frame_idx * 0x9e3779b97f4a7c15ULL);
    int is_degraded = (frame_idx >= 4);
    float pan = (float)frame_idx * 2.25f;

    for (int y = 0; y < VQM_H; y++) {
        for (int x = 0; x < VQM_W; x++) {
            float lum;
            if (y < 60) {
                /* Smooth radial sky gradient */
                float dx = ((float)x + pan) - 64.0f;
                float dy = (float)y - 12.0f;
                float r = sqrtf(dx * dx + dy * dy);
                lum = 198.0f - r * 0.92f;
            } else {
                /* Textured lower foreground */
                float fx = (float)x + pan;
                float fy = (float)y;
                lum = 86.0f + 26.0f * sinf(fx * 0.19f) + 18.0f * cosf(fy * 0.23f);
            }

            if (!is_degraded) {
                /* Clean dithered 8-bit output */
                int dither = (int)(glorp_splitmix64(&rng) & 1ULL);
                int q = (int)(lum + (float)dither * 0.5f);
                if (q < 8) q = 8;
                if (q > 248) q = 248;
                dst[y * VQM_W + x] = (uint8_t)q;
            } else {
                /* Coarse quantization (banding) in sky + 8x8 DC-offset blocking */
                int q = (int)lum;
                if (y < 60) {
                    /* Quantize sky to step size 2 -> strong 8-bit contour bands */
                    q = (q / 2) * 2;
                }
                int bx = x >> 3;
                int by = y >> 3;
                int blk_bias = ((bx * 5 + by * 3 + frame_idx) & 3) * 2 - 3;
                if (y >= 56) {
                    /* Strong 8x8 macroblock quantization & DC shift */
                    q = ((q + blk_bias) / 6) * 6 + blk_bias;
                }
                if (q < 8) q = 8;
                if (q > 248) q = 248;
                dst[y * VQM_W + x] = (uint8_t)q;
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    vqm_bank_reset();

    uint8_t *frame_buf = (uint8_t *)glorp_malloc(VQM_PIXELS);
    uint8_t *mask_buf = (uint8_t *)glorp_malloc(VQM_PIXELS);

    for (int t = 0; t < VQM_FRAMES; t++) {
        synth_video_frame(t, frame_buf);
        vqm_store_frame(t, frame_buf, VQM_PIXELS);
    }

    uint64_t h = glorp_fnv1a64_init();
    uint32_t flagged_segments = 0;

    for (int t = 0; t < VQM_FRAMES; t++) {
        vqm_load_frame(t, frame_buf, VQM_PIXELS);

        vqm_frame_metrics_t m = {0};
        vqm_analyze_banding(frame_buf, mask_buf, &m);
        vqm_analyze_blockiness(frame_buf, &m);
        vqm_store_mask(t, mask_buf, VQM_PIXELS);

        if (m.flagged) {
            flagged_segments++;
        }

        uint64_t mask_hash = XXH64(mask_buf, VQM_PIXELS, (uint64_t)t);
        h = glorp_fnv1a64_u64(h, mask_hash);
        h = glorp_fnv1a64_u64(h, m.flat_pixels);
        h = glorp_fnv1a64_u64(h, m.contour_edges);
        h = glorp_fnv1a64_u64(h, m.block_discont_count);
        h = glorp_fnv1a64_u64(h, m.blockiness_q8);
        h = glorp_fnv1a64_u64(h, m.banding_score_q8);
        h = glorp_fnv1a64_u64(h, m.flagged);

        if (t > 0) {
            int32_t tdiff = vqm_temporal_mask_diff(t - 1, t, VQM_PIXELS);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)tdiff);
        }
    }

    h = glorp_fnv1a64_u64(h, flagged_segments);
    return h;
}
