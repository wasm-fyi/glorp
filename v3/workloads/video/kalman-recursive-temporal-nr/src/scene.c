#include "kalman_nr.h"
#include <math.h>

static inline float irwin_hall_gaussian(uint64_t *rng) {
    /* Sum of 6 uniform [0, 1) variates minus 3.0 -> mean 0, variance 0.5 */
    float sum = 0.0f;
    for (int i = 0; i < 6; i++) {
        uint64_t r = glorp_splitmix64(rng);
        sum += (float)(r >> 40) * (1.0f / 16777216.0f);
    }
    return (sum - 3.0f) * 1.41421356f; /* variance ~ 1.0 */
}

void synthesize_camera_frame(int frame_idx, float *clean_out, float *noisy_out, uint64_t *rng) {
    /* Moving foreground square and ellipse */
    float obj1_x = 24.0f + (float)frame_idx * 5.2f;
    float obj1_y = 30.0f + (float)frame_idx * 2.1f;
    float obj2_cx = 122.0f - (float)frame_idx * 4.0f;
    float obj2_cy = 74.0f + 14.0f * sinf((float)frame_idx * 0.45f);

    /* Sensor read + shot noise std dev (~11.5 luma levels on 0..255 scale) */
    const float noise_sigma = 11.5f;

    for (int y = 0; y < FRAME_H; y++) {
        float fy = (float)y;
        for (int x = 0; x < FRAME_W; x++) {
            float fx = (float)x;
            /* Static textured background: brick/checker + smooth illumination gradient */
            float grad = 42.0f + 0.55f * fx + 0.35f * fy;
            float texture = 18.0f * sinf(fx * 0.14f) * cosf(fy * 0.17f)
                          + 10.0f * sinf((fx + fy) * 0.08f);
            float luma = grad + texture;

            /* Sharp static architectural edges */
            if ((x >= 12 && x <= 148) && (y == 18 || y == 104)) {
                luma = 208.0f;
            }
            if ((x == 80) && (y >= 20 && y <= 102)) {
                luma = 64.0f;
            }

            /* Moving object 1: textured rectangle */
            if (fx >= obj1_x && fx < obj1_x + 26.0f && fy >= obj1_y && fy < obj1_y + 22.0f) {
                float lx = fx - obj1_x;
                float ly = fy - obj1_y;
                luma = 185.0f + 22.0f * cosf(lx * 0.35f) * sinf(ly * 0.35f);
            }

            /* Moving object 2: bright circular beacon */
            float dx = fx - obj2_cx;
            float dy = fy - obj2_cy;
            float d2 = dx * dx + dy * dy;
            if (d2 < 196.0f) {
                luma = 225.0f - 0.35f * d2;
            }

            if (luma < 0.0f) luma = 0.0f;
            if (luma > 255.0f) luma = 255.0f;

            int idx = y * FRAME_W + x;
            clean_out[idx] = luma;

            float n = luma + noise_sigma * irwin_hall_gaussian(rng);
            if (n < 0.0f) n = 0.0f;
            if (n > 255.0f) n = 255.0f;
            noisy_out[idx] = n;
        }
    }
}
