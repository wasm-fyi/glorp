#include "fsr1.h"
#include <math.h>

/*
 * Synthesizes a 16:9 test frame rich in sharp diagonal edges, rotated HUD bars,
 * concentric rings, and smooth sky/vignette gradients to exercise EASU edge
 * direction detection and RCAS contrast-adaptive sharpening.
 */
void fsr1_synthesize_frame(FsrFrame *frame, int32_t frame_idx) {
    const int32_t w = frame->width;
    const int32_t h = frame->height;
    const float phase = (float)frame_idx * 0.37f;

    for (int32_t y = 0; y < h; y++) {
        float ny = ((float)y + 0.5f) / (float)h;
        for (int32_t x = 0; x < w; x++) {
            float nx = ((float)x + 0.5f) / (float)w;

            /* Smooth twilight sky + horizon gradient */
            float r = 0.08f + 0.35f * ny * ny;
            float g = 0.14f + 0.28f * (1.0f - ny) + 0.12f * ny;
            float b = 0.32f + 0.48f * (1.0f - ny);

            /* Rotated high-contrast architectural diagonal silhouette */
            float diag1 = (nx - 0.5f) * 0.866f + (ny - 0.48f) * 0.5f - 0.04f * sinf(phase + nx * 6.0f);
            if (diag1 > 0.0f && ny > 0.30f) {
                r = 0.72f - 0.25f * nx;
                g = 0.45f + 0.15f * ny;
                b = 0.22f;
            }

            /* Crisp angled geometric wedge (exercises anisotropic Lanczos kernel) */
            float wx = nx - (0.34f + 0.03f * (float)frame_idx);
            float wy = ny - 0.52f;
            float wedge = wx * 0.6f - wy * 0.8f;
            if (wedge > -0.06f && wedge < 0.06f && wx * wx + wy * wy < 0.09f) {
                r = 0.94f;
                g = 0.86f;
                b = 0.34f;
            }

            /* Circular reticle / concentric ring pattern */
            float cx = nx - 0.72f;
            float cy = (ny - 0.45f) * ((float)h / (float)w);
            float dist = sqrtf(cx * cx + cy * cy);
            if (dist < 0.22f) {
                float ring = sinf(dist * 110.0f - phase * 2.0f);
                float mask = ring > 0.15f ? 0.90f : 0.15f;
                r = 0.20f + 0.65f * mask;
                g = 0.55f * mask + 0.25f;
                b = 0.85f * (1.0f - 0.5f * mask);
            }

            /* Fine checkerboard HUD patch in top-left corner */
            if (x >= 8 && x < 40 && y >= 8 && y < 28) {
                int32_t cb = ((x >> 1) ^ (y >> 1) ^ frame_idx) & 1;
                float v = cb ? 0.92f : 0.10f;
                r = v;
                g = v * 0.95f;
                b = cb ? 0.78f : 0.22f;
            }

            size_t idx = (size_t)(y * w + x) * 4u;
            frame->rgba[idx + 0] = r;
            frame->rgba[idx + 1] = g;
            frame->rgba[idx + 2] = b;
            frame->rgba[idx + 3] = 1.0f;
        }
    }
}
