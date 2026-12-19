#include "kcf.hpp"
#include <math.h>

void synth_video_frame(int frame_idx, float *luma_out, BBox *gt1_out, BBox *gt2_out) {
    float t = (float)frame_idx;
    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ (uint64_t)(frame_idx * 0x517cc1b727220a95ULL);

    /* Target 1: diagonal translation + gentle scale expansion */
    BBox b1;
    b1.cx = 52.0f + t * 4.4f;
    b1.cy = 48.0f + t * 2.7f;
    b1.w = 34.0f + t * 0.30f;
    b1.h = 34.0f + t * 0.30f;
    *gt1_out = b1;

    /* Target 2: curved sinusoidal trajectory with partial occlusion around frames 12..15 */
    BBox b2;
    b2.cx = 178.0f - t * 3.8f;
    b2.cy = 112.0f + 24.0f * sinf(t * 0.28f);
    b2.w = 30.0f;
    b2.h = 30.0f;
    *gt2_out = b2;

    for (int y = 0; y < VIDEO_H; y++) {
        float fy = (float)y;
        for (int x = 0; x < VIDEO_W; x++) {
            float fx = (float)x;
            /* Cluttered textured background */
            float bg = 68.0f + 22.0f * sinf(fx * 0.09f) * cosf(fy * 0.08f)
                     + 12.0f * cosf((fx - fy) * 0.14f)
                     + 0.18f * fx;

            float luma = bg;

            /* Target 1: rich high-contrast radial + checkerboard texture */
            float dx1 = fx - b1.cx;
            float dy1 = fy - b1.cy;
            if (fabsf(dx1) <= b1.w * 0.5f && fabsf(dy1) <= b1.h * 0.5f) {
                float u = dx1 / (b1.w * 0.5f);
                float v = dy1 / (b1.h * 0.5f);
                float pat = 85.0f * cosf(u * 9.4f) * sinf(v * 9.4f)
                          + 35.0f * cosf(sqrtf(u * u + v * v) * 10.0f);
                luma = 142.0f + pat;
            }

            /* Target 2: oriented striped diamond patch */
            float dx2 = fx - b2.cx;
            float dy2 = fy - b2.cy;
            if (fabsf(dx2) <= b2.w * 0.5f && fabsf(dy2) <= b2.h * 0.5f) {
                float pat = 72.0f * sinf((dx2 * 0.65f + dy2 * 0.45f) * 0.85f)
                          + 28.0f * cosf((dx2 - dy2) * 0.6f);
                luma = 135.0f + pat;
            }

            /* Static foreground occluder pillar partially crossing Target 2 mid-sequence */
            if (frame_idx >= 12 && frame_idx <= 15 && x >= 118 && x < 128 && y >= 85 && y < 145) {
                luma = 48.0f + 6.0f * sinf(fy * 0.4f);
            }

            /* Deterministic sensor noise */
            float noise = ((float)(glorp_splitmix64(&rng) >> 42) * (1.0f / 4194304.0f) - 0.5f) * 6.0f;
            luma += noise;
            if (luma < 0.0f) luma = 0.0f;
            if (luma > 255.0f) luma = 255.0f;
            luma_out[y * VIDEO_W + x] = luma;
        }
    }
}
