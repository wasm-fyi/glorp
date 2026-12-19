#include "tsp_art.h"
#include <math.h>

static inline float clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static inline float smoothstepf(float edge0, float edge1, float x) {
    float t = clamp01((x - edge0) / (edge1 - edge0));
    return t * t * (3.0f - 2.0f * t);
}

static inline float gauss2d(float dx, float dy, float sx, float sy) {
    float rx = dx / sx;
    float ry = dy / sy;
    return expf(-0.5f * (rx * rx + ry * ry));
}

void density_synthesize_portrait(DensityField *df) {
    df->luma    = (float *)glorp_malloc((size_t)TSP_IMG_PIXELS * sizeof(float));
    df->sobel   = (float *)glorp_malloc((size_t)TSP_IMG_PIXELS * sizeof(float));
    df->density = (float *)glorp_malloc((size_t)TSP_IMG_PIXELS * sizeof(float));
    df->cdf     = (float *)glorp_malloc((size_t)TSP_IMG_PIXELS * sizeof(float));

    const float inv_w = 1.0f / (float)TSP_IMG_W;
    const float inv_h = 1.0f / (float)TSP_IMG_H;

    /* Key light direction (normalized): upper-left front */
    const float lx = -0.42f;
    const float ly = -0.36f;
    const float lz =  0.833f;

    for (uint32_t y = 0u; y < TSP_IMG_H; y++) {
        float fy = ((float)y + 0.5f) * inv_h;
        for (uint32_t x = 0u; x < TSP_IMG_W; x++) {
            float fx = ((float)x + 0.5f) * inv_w;

            /* Studio backdrop with gentle radial vignette */
            float vx = (fx - 0.5f) * 2.0f;
            float vy = (fy - 0.48f) * 2.0f;
            float rad2 = vx * vx + vy * vy;
            float vignette = clamp01(1.0f - 0.42f * rad2);
            float lum = (0.76f - 0.14f * fy) * (0.58f + 0.42f * vignette);

            /* Shoulders & collar silhouette */
            float sh_x = (fx - 0.5f) / 0.44f;
            float sh_y = (fy - 0.96f) / 0.24f;
            float shoulder_r = sqrtf(sh_x * sh_x + sh_y * sh_y);
            float shoulder_mask = 1.0f - smoothstepf(0.88f, 1.02f, shoulder_r);
            float collar_v = smoothstepf(0.05f, 0.14f, fabsf(fx - 0.5f) + 0.55f * (fy - 0.78f));
            float garment_lum = 0.22f + 0.10f * (1.0f - fx) + 0.18f * (1.0f - collar_v);
            lum = lum * (1.0f - shoulder_mask) + garment_lum * shoulder_mask;

            /* Neck cylinder shading */
            float neck_dx = (fx - 0.5f) / 0.095f;
            float neck_in = (1.0f - smoothstepf(0.85f, 1.08f, fabsf(neck_dx))) *
                            smoothstepf(0.60f, 0.68f, fy) *
                            (1.0f - smoothstepf(0.84f, 0.92f, fy));
            float neck_shade = 0.48f + 0.24f * clamp01(-neck_dx * 0.6f + 0.4f);
            float chin_shadow = 1.0f - 0.35f * gauss2d(fx - 0.5f, fy - 0.71f, 0.09f, 0.045f);
            lum = lum * (1.0f - neck_in) + (neck_shade * chin_shadow) * neck_in;

            /* Hair crown & framing silhouette behind face */
            float hair_dx = (fx - 0.5f) / 0.265f;
            float hair_dy = (fy - 0.40f) / 0.33f;
            float hair_r = sqrtf(hair_dx * hair_dx + hair_dy * hair_dy);
            float hair_wave = 0.025f * sinf(fx * 28.0f + fy * 12.0f) + 0.015f * cosf(fy * 36.0f);
            float hair_mask = (1.0f - smoothstepf(0.90f, 1.04f, hair_r + hair_wave)) *
                              (1.0f - smoothstepf(0.62f, 0.74f, fy));
            float hair_tone = 0.14f + 0.10f * sinf(fx * 42.0f - fy * 14.0f) * 0.5f +
                              0.10f * gauss2d(fx - 0.43f, fy - 0.24f, 0.12f, 0.07f);
            lum = lum * (1.0f - hair_mask) + clamp01(hair_tone) * hair_mask;

            /* Elliptical head / face */
            float hx = (fx - 0.5f) / 0.215f;
            float hy = (fy - 0.455f) / 0.275f;
            /* Slight jaw taper below mid-face */
            if (hy > 0.1f) {
                hx *= (1.0f + 0.16f * (hy - 0.1f));
            }
            float hr2 = hx * hx + hy * hy;
            float face_mask = 1.0f - smoothstepf(0.90f, 1.02f, sqrtf(hr2));

            if (face_mask > 0.001f) {
                float nz = sqrtf(clamp01(1.0f - hr2 * 0.85f));
                float ndotl = clamp01(hx * lx + hy * ly + nz * lz);
                float rim = powf(clamp01(1.0f - nz), 2.2f) * clamp01(hx * 0.8f + 0.2f);
                float skin = 0.40f + 0.48f * ndotl + 0.14f * rim;

                /* Hairline bangs / forehead shadow */
                float bangs = 1.0f - 0.68f * (1.0f - smoothstepf(0.22f, 0.31f + 0.03f * sinf(fx * 24.0f), fy));
                skin *= bangs;

                /* Eye sockets */
                skin -= 0.18f * gauss2d(fx - 0.415f, fy - 0.425f, 0.048f, 0.032f);
                skin -= 0.20f * gauss2d(fx - 0.585f, fy - 0.425f, 0.048f, 0.032f);

                /* Eyebrows */
                float brow_l = gauss2d(fx - 0.415f, fy - (0.376f + 0.18f * (fx - 0.415f) * (fx - 0.415f) * 8.0f), 0.042f, 0.009f);
                float brow_r = gauss2d(fx - 0.585f, fy - (0.376f + 0.18f * (fx - 0.585f) * (fx - 0.585f) * 8.0f), 0.042f, 0.009f);
                skin -= 0.42f * (brow_l + brow_r);

                /* Eyes: sclera + dark iris + catchlight */
                float eye_l = gauss2d(fx - 0.418f, fy - 0.425f, 0.028f, 0.014f);
                float eye_r = gauss2d(fx - 0.582f, fy - 0.425f, 0.028f, 0.014f);
                skin += 0.22f * (eye_l + eye_r);
                float iris_l = gauss2d(fx - 0.418f, fy - 0.425f, 0.012f, 0.012f);
                float iris_r = gauss2d(fx - 0.582f, fy - 0.425f, 0.012f, 0.012f);
                skin -= 0.65f * (iris_l + iris_r);
                float spec_l = gauss2d(fx - 0.413f, fy - 0.420f, 0.004f, 0.004f);
                float spec_r = gauss2d(fx - 0.577f, fy - 0.420f, 0.004f, 0.004f);
                skin += 0.45f * (spec_l + spec_r);

                /* Nose bridge highlight & nostrils shadow */
                skin += 0.14f * gauss2d(fx - 0.495f, fy - 0.485f, 0.014f, 0.055f);
                skin -= 0.22f * gauss2d(fx - 0.508f, fy - 0.545f, 0.028f, 0.014f);
                skin -= 0.24f * gauss2d(fx - 0.482f, fy - 0.542f, 0.009f, 0.008f);
                skin -= 0.24f * gauss2d(fx - 0.518f, fy - 0.542f, 0.009f, 0.008f);

                /* Lips & mouth line */
                float upper_lip = gauss2d(fx - 0.500f, fy - 0.606f, 0.044f, 0.011f);
                float mouth_line = gauss2d(fx - 0.500f, fy - 0.616f, 0.048f, 0.0045f);
                float lower_lip_hi = gauss2d(fx - 0.500f, fy - 0.628f, 0.034f, 0.010f);
                float lower_lip_sh = gauss2d(fx - 0.500f, fy - 0.642f, 0.030f, 0.009f);
                skin -= 0.28f * upper_lip + 0.45f * mouth_line + 0.16f * lower_lip_sh;
                skin += 0.14f * lower_lip_hi;

                /* Cheekbone & nasolabial subtle contrast */
                skin += 0.08f * gauss2d(fx - 0.39f, fy - 0.50f, 0.045f, 0.035f);
                skin -= 0.10f * gauss2d(fx - 0.62f, fy - 0.53f, 0.040f, 0.055f);

                skin = clamp01(skin);
                lum = lum * (1.0f - face_mask) + skin * face_mask;
            }

            df->luma[y * TSP_IMG_W + x] = clamp01(lum);
        }
    }

    /* 3x3 Sobel edge importance */
    float max_sobel = 1e-6f;
    for (uint32_t y = 0u; y < TSP_IMG_H; y++) {
        uint32_t ym = (y > 0u) ? (y - 1u) : 0u;
        uint32_t yp = (y + 1u < TSP_IMG_H) ? (y + 1u) : (TSP_IMG_H - 1u);
        for (uint32_t x = 0u; x < TSP_IMG_W; x++) {
            uint32_t xm = (x > 0u) ? (x - 1u) : 0u;
            uint32_t xp = (x + 1u < TSP_IMG_W) ? (x + 1u) : (TSP_IMG_W - 1u);

            float a = df->luma[ym * TSP_IMG_W + xm];
            float b = df->luma[ym * TSP_IMG_W + x ];
            float c = df->luma[ym * TSP_IMG_W + xp];
            float d = df->luma[y  * TSP_IMG_W + xm];
            float f = df->luma[y  * TSP_IMG_W + xp];
            float g = df->luma[yp * TSP_IMG_W + xm];
            float h = df->luma[yp * TSP_IMG_W + x ];
            float k = df->luma[yp * TSP_IMG_W + xp];

            float gx = (c + 2.0f * f + k) - (a + 2.0f * d + g);
            float gy = (g + 2.0f * h + k) - (a + 2.0f * b + c);
            float mag = sqrtf(gx * gx + gy * gy);
            df->sobel[y * TSP_IMG_W + x] = mag;
            if (mag > max_sobel) max_sobel = mag;
        }
    }

    /* Combine tonal darkness + normalized Sobel edge importance & build CDF */
    float inv_max_s = 1.0f / max_sobel;
    double sum = 0.0;
    for (uint32_t i = 0u; i < TSP_IMG_PIXELS; i++) {
        float s_norm = clamp01(df->sobel[i] * inv_max_s);
        df->sobel[i] = s_norm;
        float darkness = 1.0f - df->luma[i];
        float w = 0.02f + 0.63f * darkness + 0.35f * s_norm;
        df->density[i] = w;
        sum += (double)w;
        df->cdf[i] = (float)sum;
    }

    df->total_density = (float)sum;
    float inv_sum = 1.0f / (float)sum;
    for (uint32_t i = 0u; i < TSP_IMG_PIXELS; i++) {
        df->cdf[i] *= inv_sum;
    }
    df->cdf[TSP_IMG_PIXELS - 1u] = 1.0f;
}

void density_sample_stipples(const DensityField *df, StippleSet *ss, uint32_t count, uint64_t seed) {
    ss->count  = count;
    ss->px     = (float *)glorp_malloc((size_t)count * sizeof(float));
    ss->py     = (float *)glorp_malloc((size_t)count * sizeof(float));
    ss->bias   = (float *)glorp_malloc((size_t)count * sizeof(float));
    ss->weight = (float *)glorp_malloc((size_t)count * sizeof(float));

    uint64_t rng = seed;
    const float inv_n = 1.0f / (float)count;

    for (uint32_t i = 0u; i < count; i++) {
        float j0 = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFFFu) * (1.0f / 16777216.0f);
        float jx = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFFFu) * (1.0f / 16777216.0f);
        float jy = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFFFu) * (1.0f / 16777216.0f);

        float u = ((float)i + 0.1f + 0.8f * j0) * inv_n;
        if (u >= 1.0f) u = 0.999999f;

        /* Binary search CDF */
        uint32_t lo = 0u;
        uint32_t hi = TSP_IMG_PIXELS - 1u;
        while (lo < hi) {
            uint32_t mid = (lo + hi) >> 1;
            if (df->cdf[mid] < u) {
                lo = mid + 1u;
            } else {
                hi = mid;
            }
        }

        uint32_t py = lo / TSP_IMG_W;
        uint32_t px = lo - py * TSP_IMG_W;

        /* Sub-pixel placement with tiny unique offset so all initial sites are distinct */
        float sx = (float)px + 0.15f + 0.70f * jx;
        float sy = (float)py + 0.15f + 0.70f * jy;
        if (sx < 0.25f) sx = 0.25f;
        if (sx > (float)TSP_IMG_W - 0.25f) sx = (float)TSP_IMG_W - 0.25f;
        if (sy < 0.25f) sy = 0.25f;
        if (sy > (float)TSP_IMG_H - 0.25f) sy = (float)TSP_IMG_H - 0.25f;

        ss->px[i] = sx;
        ss->py[i] = sy;
        ss->bias[i] = 0.0f;
        ss->weight[i] = 0.0f;
    }
}
