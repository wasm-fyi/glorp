module haar;

import types;

extern (C) @nogc nothrow:

// In-place 8-point orthonormal 3-level 1D forward Haar transform
void haar1dForward8(float* d, size_t stride) @nogc nothrow {
    float[8] tmp;

    // Level 1: 8 -> 4 approx + 4 detail
    for (size_t i = 0; i < 4; i++) {
        const float a = d[(2 * i) * stride];
        const float b = d[(2 * i + 1) * stride];
        tmp[i]     = (a + b) * INV_SQRT2;
        tmp[4 + i] = (a - b) * INV_SQRT2;
    }

    // Level 2: 4 -> 2 approx + 2 detail
    float[4] tmp2;
    for (size_t i = 0; i < 2; i++) {
        const float a = tmp[2 * i];
        const float b = tmp[2 * i + 1];
        tmp2[i]     = (a + b) * INV_SQRT2;
        tmp2[2 + i] = (a - b) * INV_SQRT2;
    }

    // Level 3: 2 -> 1 DC + 1 detail
    d[0 * stride] = (tmp2[0] + tmp2[1]) * INV_SQRT2;
    d[1 * stride] = (tmp2[0] - tmp2[1]) * INV_SQRT2;
    d[2 * stride] = tmp2[2];
    d[3 * stride] = tmp2[3];
    d[4 * stride] = tmp[4];
    d[5 * stride] = tmp[5];
    d[6 * stride] = tmp[6];
    d[7 * stride] = tmp[7];
}

// In-place 8-point orthonormal 3-level 1D inverse Haar transform
void haar1dInverse8(float* d, size_t stride) @nogc nothrow {
    float[4] tmp2;
    // Level 3 inverse: 2 -> 2
    const float c0 = d[0 * stride];
    const float c1 = d[1 * stride];
    tmp2[0] = (c0 + c1) * INV_SQRT2;
    tmp2[1] = (c0 - c1) * INV_SQRT2;
    tmp2[2] = d[2 * stride];
    tmp2[3] = d[3 * stride];

    // Level 2 inverse: 4 -> 4
    float[8] tmp;
    for (size_t i = 0; i < 2; i++) {
        const float a = tmp2[i];
        const float b = tmp2[2 + i];
        tmp[2 * i]     = (a + b) * INV_SQRT2;
        tmp[2 * i + 1] = (a - b) * INV_SQRT2;
    }
    tmp[4] = d[4 * stride];
    tmp[5] = d[5 * stride];
    tmp[6] = d[6 * stride];
    tmp[7] = d[7 * stride];

    // Level 1 inverse: 8 -> 8
    for (size_t i = 0; i < 4; i++) {
        const float a = tmp[i];
        const float b = tmp[4 + i];
        d[(2 * i) * stride]     = (a + b) * INV_SQRT2;
        d[(2 * i + 1) * stride] = (a - b) * INV_SQRT2;
    }
}

// Orthonormal 2D 8x8 forward Haar transform
void haar2dForward8x8(float* patch) @nogc nothrow {
    for (size_t r = 0; r < 8; r++) {
        haar1dForward8(patch + r * 8, 1);
    }
    for (size_t c = 0; c < 8; c++) {
        haar1dForward8(patch + c, 8);
    }
}

// Orthonormal 2D 8x8 inverse Haar transform
void haar2dInverse8x8(float* patch) @nogc nothrow {
    for (size_t c = 0; c < 8; c++) {
        haar1dInverse8(patch + c, 8);
    }
    for (size_t r = 0; r < 8; r++) {
        haar1dInverse8(patch + r * 8, 1);
    }
}

// Orthonormal 1D forward Haar along the 3rd (group) dimension of an 8x8xK stack
// Stack layout: stack[k * 64 + pix], where K is a power of 2 in {1, 2, 4, 8, 16}.
void haar1dGroupForward(float* stack, size_t K) @nogc nothrow {
    if (K <= 1) return;

    float[16] buf;
    for (size_t pix = 0; pix < BLOCK_PIXELS; pix++) {
        // Multi-level dyadic Haar on len = K, K/2, ..., 2
        size_t len = K;
        while (len >= 2) {
            const size_t half = len >> 1;
            for (size_t i = 0; i < half; i++) {
                const float a = stack[(2 * i) * BLOCK_PIXELS + pix];
                const float b = stack[(2 * i + 1) * BLOCK_PIXELS + pix];
                buf[i]        = (a + b) * INV_SQRT2;
                buf[half + i] = (a - b) * INV_SQRT2;
            }
            for (size_t i = 0; i < len; i++) {
                stack[i * BLOCK_PIXELS + pix] = buf[i];
            }
            len = half;
        }
    }
}

// Orthonormal 1D inverse Haar along the 3rd (group) dimension of an 8x8xK stack
void haar1dGroupInverse(float* stack, size_t K) @nogc nothrow {
    if (K <= 1) return;

    float[16] buf;
    for (size_t pix = 0; pix < BLOCK_PIXELS; pix++) {
        size_t len = 2;
        while (len <= K) {
            const size_t half = len >> 1;
            for (size_t i = 0; i < half; i++) {
                const float a = stack[i * BLOCK_PIXELS + pix];
                const float b = stack[(half + i) * BLOCK_PIXELS + pix];
                buf[2 * i]     = (a + b) * INV_SQRT2;
                buf[2 * i + 1] = (a - b) * INV_SQRT2;
            }
            for (size_t i = 0; i < len; i++) {
                stack[i * BLOCK_PIXELS + pix] = buf[i];
            }
            len <<= 1;
        }
    }
}

// Precomputes 2D Haar transforms (and hard-thresholded copies for robust block-matching)
// for every valid 8x8 patch across all frames in the 64-bit workspace cache.
void precomputeHaar2dCache(VideoWorkspace* ws, const float* img, bool buildThresh) @nogc nothrow {
    const float thresh = LAMBDA_2D * NOISE_SIGMA;

    for (size_t f = 0; f < NUM_FRAMES; f++) {
        for (size_t y = 0; y < VideoWorkspace.PATCH_GRID; y++) {
            for (size_t x = 0; x < VideoWorkspace.PATCH_GRID; x++) {
                const size_t dstOff = patchCacheOffset(f, y, x);
                float* dst = &ws.haar2dCache[dstOff];

                // Extract 8x8 spatial patch
                for (size_t py = 0; py < BLOCK_SIZE; py++) {
                    const size_t rowBase = pixelIndex(f, y + py, x);
                    for (size_t px = 0; px < BLOCK_SIZE; px++) {
                        dst[py * BLOCK_SIZE + px] = img[rowBase + px];
                    }
                }

                // Forward 2D 8x8 Haar transform
                haar2dForward8x8(dst);

                if (buildThresh) {
                    float* thDst = &ws.haar2dThreshCache[dstOff];
                    thDst[0] = dst[0]; // Always preserve DC coefficient
                    for (size_t i = 1; i < BLOCK_PIXELS; i++) {
                        const float v = dst[i];
                        thDst[i] = (glorp_fabsf(v) < thresh) ? 0.0f : v;
                    }
                }
            }
        }
    }
}
