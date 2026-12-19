module scene;

import types;

nothrow @nogc:

pragma(inline, true)
float clamp255(float v) {
    return v < 0.0f ? 0.0f : (v > 255.0f ? 255.0f : v);
}

// Deterministic pseudo-noise in [-1, 1] using SplitMix64 hash of integer coordinates
float hashNoise(int x, int y, ulong seed) {
    ulong s = seed ^ (cast(ulong)(x & 0xFFFF) * 0x9E3779B97F4A7C15UL)
                   ^ (cast(ulong)(y & 0xFFFF) * 0xBF58476D1CE4E5B9UL);
    ulong h = splitMix64(s);
    float u = cast(float)(h & 0xFFFFFFu) * (1.0f / 16777216.0f);
    return u * 2.0f - 1.0f;
}

// Smooth bilinear value noise for natural organic textures
float smoothNoise(float x, float y, ulong seed) {
    int ix = cast(int)x;
    int iy = cast(int)y;
    if (x < 0.0f && x != cast(float)ix) --ix;
    if (y < 0.0f && y != cast(float)iy) --iy;
    float fx = x - cast(float)ix;
    float fy = y - cast(float)iy;
    fx = fx * fx * (3.0f - 2.0f * fx);
    fy = fy * fy * (3.0f - 2.0f * fy);

    float n00 = hashNoise(ix, iy, seed);
    float n10 = hashNoise(ix + 1, iy, seed);
    float n01 = hashNoise(ix, iy + 1, seed);
    float n11 = hashNoise(ix + 1, iy + 1, seed);

    float nx0 = n00 + fx * (n10 - n00);
    float nx1 = n01 + fx * (n11 - n01);
    return nx0 + fy * (nx1 - nx0);
}

void synthesizeScene(int sceneId, ref Scene sc) {
    ulong seed = sceneId == 0 ? 0x1337C0DECAFEBABEUL : 0xFEEDFACE8BADF00DUL;

    if (sceneId == 0) {
        // Scene 0: Multi-toned warm terracotta/gold/crimson ceramic vase + fruit foreground
        // against cool sky-blue / pine-green / slate-gray textured background.
        sc.initBox = Rect(12, 10, 52, 55);

        for (int y = 0; y < IMG_H; ++y) {
            float fy = cast(float)y;
            for (int x = 0; x < IMG_W; ++x) {
                float fx = cast(float)x;
                int idx = y * IMG_W + x;

                // Foreground shape: vase body (ellipsoid) + flared neck + base ring
                float dx = (fx - 32.0f) / 14.5f;
                float dy = (fy - 36.0f) / 15.0f;
                float rBody = dx * dx + dy * dy;

                bool inNeck = (fabsF(fx - 32.0f) <= 5.5f + 0.18f * (22.0f - fy)) && (fy >= 14.0f && fy <= 26.0f);
                bool inRim = (fabsF(fx - 32.0f) <= 9.0f) && (fy >= 13.0f && fy <= 17.0f);
                bool inFg = (rBody <= 1.0f) || inNeck || inRim;

                float nLow = smoothNoise(fx * 0.14f, fy * 0.14f, seed);
                float nHi = hashNoise(x, y, seed ^ 0x55AAUL);

                if (inFg) {
                    sc.gtMask[idx] = 1;
                    // Multi-modal foreground colors (crimson body, golden specular band, warm amber shadow)
                    float shade = 0.65f + 0.35f * (1.0f - (fx - 24.0f) * 0.03f);
                    float band = fabsF(fy - 34.0f) < 4.5f ? 1.0f : 0.0f;
                    float r = (192.0f + 38.0f * band) * shade + 18.0f * nLow + 6.0f * nHi;
                    float g = (76.0f + 96.0f * band) * shade + 14.0f * nLow + 5.0f * nHi;
                    float b = (52.0f + 22.0f * band) * shade + 10.0f * nLow + 4.0f * nHi;
                    sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                } else {
                    sc.gtMask[idx] = 0;
                    // Multi-modal background: upper cool sky gradient, lower dark pine/slate texture
                    if (y < 38) {
                        float t = fy / 38.0f;
                        float r = 48.0f + 30.0f * t + 16.0f * nLow + 5.0f * nHi;
                        float g = 104.0f + 42.0f * t + 18.0f * nLow + 5.0f * nHi;
                        float b = 178.0f + 46.0f * (1.0f - t) + 15.0f * nLow + 6.0f * nHi;
                        sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                    } else {
                        float checker = (((x >> 2) ^ (y >> 2)) & 1) != 0 ? 18.0f : -12.0f;
                        float r = 38.0f + checker + 14.0f * nLow + 6.0f * nHi;
                        float g = 88.0f + checker + 16.0f * nLow + 5.0f * nHi;
                        float b = 74.0f + checker + 14.0f * nLow + 5.0f * nHi;
                        sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                    }
                }
            }
        }
    } else {
        // Scene 1: Concave crescent + inner jewel foreground (warm saffron/coral/ivory)
        // against deep indigo / emerald / violet diagonally striped background.
        sc.initBox = Rect(10, 10, 54, 54);

        for (int y = 0; y < IMG_H; ++y) {
            float fy = cast(float)y;
            for (int x = 0; x < IMG_W; ++x) {
                float fx = cast(float)x;
                int idx = y * IMG_W + x;

                float dOuter2 = (fx - 31.0f) * (fx - 31.0f) + (fy - 32.0f) * (fy - 32.0f);
                float dCut2 = (fx - 39.0f) * (fx - 39.0f) + (fy - 29.0f) * (fy - 29.0f);
                bool inCrescent = (dOuter2 <= 17.5f * 17.5f) && (dCut2 >= 11.5f * 11.5f);
                bool inStar = (fabsF(fx - 43.0f) + fabsF(fy - 30.0f)) <= 5.5f;
                bool inFg = inCrescent || inStar;

                float nLow = smoothNoise(fx * 0.16f, fy * 0.16f, seed);
                float nHi = hashNoise(x, y, seed ^ 0xA55AUL);

                if (inFg) {
                    sc.gtMask[idx] = 1;
                    if (inStar) {
                        float r = 242.0f + 10.0f * nLow + 4.0f * nHi;
                        float g = 216.0f + 12.0f * nLow + 4.0f * nHi;
                        float b = 132.0f + 10.0f * nLow + 4.0f * nHi;
                        sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                    } else {
                        float radial = sqrtF(dOuter2) / 17.5f;
                        float r = 224.0f - 36.0f * radial + 18.0f * nLow + 6.0f * nHi;
                        float g = 134.0f + 48.0f * (1.0f - radial) + 16.0f * nLow + 5.0f * nHi;
                        float b = 48.0f + 28.0f * radial + 12.0f * nLow + 5.0f * nHi;
                        sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                    }
                } else {
                    sc.gtMask[idx] = 0;
                    bool stripe = (((x + y) >> 3) & 1) != 0;
                    float r = (stripe ? 34.0f : 56.0f) + 15.0f * nLow + 5.0f * nHi;
                    float g = (stripe ? 66.0f : 42.0f) + 16.0f * nLow + 5.0f * nHi;
                    float b = (stripe ? 128.0f : 148.0f) + 18.0f * nLow + 6.0f * nHi;
                    sc.pixels[idx] = RGB(clamp255(r), clamp255(g), clamp255(b));
                }
            }
        }
    }
}
