#include "potree.h"

// Boucheny / Potree Eye-Dome Lighting (EDL) depth-neighbor shader for un-normaled LiDAR scans
void apply_eye_dome_lighting(
    int w, int h,
    const float* depth_buf,
    const uint8_t* rgb_in,
    uint8_t* rgba_out,
    float edl_strength,
    float edl_radius,
    PotreeStats* stats
) {
    // 8 radial tap directions on unit circle
    static const float dirs[8][2] = {
        { 1.0f,  0.0f}, { 0.70710678f,  0.70710678f},
        { 0.0f,  1.0f}, {-0.70710678f,  0.70710678f},
        {-1.0f,  0.0f}, {-0.70710678f, -0.70710678f},
        { 0.0f, -1.0f}, { 0.70710678f, -0.70710678f}
    };

    const float LOG2_E = 1.44269504f;

    for (int py = 0; py < h; ++py) {
        float sky_t = (float)py / (float)h;
        for (int px = 0; px < w; ++px) {
            int idx = py * w + px;
            int out_off = idx * 4;
            float d = depth_buf[idx];

            if (UNLIKELY(d >= 1e5f)) {
                // Background sky gradient
                rgba_out[out_off + 0] = (uint8_t)(28.0f + 35.0f * sky_t);
                rgba_out[out_off + 1] = (uint8_t)(42.0f + 48.0f * sky_t);
                rgba_out[out_off + 2] = (uint8_t)(68.0f + 56.0f * sky_t);
                rgba_out[out_off + 3] = 255;
                continue;
            }

            stats->pixels_edl_shaded++;
            float log_d = logf(d) * LOG2_E;
            float response = 0.0f;

            // Multi-scale neighbor horizon occlusion in log2(depth) space
            for (int scale = 0; scale < 2; ++scale) {
                float r = edl_radius * (scale == 0 ? 1.0f : 2.2f);
                for (int k = 0; k < 8; ++k) {
                    int nx = px + (int)(dirs[k][0] * r + (dirs[k][0] >= 0 ? 0.5f : -0.5f));
                    int ny = py + (int)(dirs[k][1] * r + (dirs[k][1] >= 0 ? 0.5f : -0.5f));
                    if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
                    float nd = depth_buf[ny * w + nx];
                    if (nd >= 1e5f) continue;
                    float log_nd = logf(nd) * LOG2_E;
                    float diff = log_d - log_nd;
                    if (diff > 0.0f) {
                        response += diff / r;
                    }
                }
            }

            response /= 16.0f;
            float shade = expf(-response * 180.0f * edl_strength);
            shade = clampf(shade, 0.14f, 1.0f);

            // Subtle atmospheric depth fog
            float fog = clampf((d - 18.0f) / 48.0f, 0.0f, 0.45f);
            float r_c = ((float)rgb_in[idx * 3 + 0] * shade) * (1.0f - fog) + 52.0f * fog;
            float g_c = ((float)rgb_in[idx * 3 + 1] * shade) * (1.0f - fog) + 68.0f * fog;
            float b_c = ((float)rgb_in[idx * 3 + 2] * shade) * (1.0f - fog) + 96.0f * fog;

            rgba_out[out_off + 0] = (uint8_t)clampf(r_c + 0.5f, 0.0f, 255.0f);
            rgba_out[out_off + 1] = (uint8_t)clampf(g_c + 0.5f, 0.0f, 255.0f);
            rgba_out[out_off + 2] = (uint8_t)clampf(b_c + 0.5f, 0.0f, 255.0f);
            rgba_out[out_off + 3] = 255;
        }
    }
}
