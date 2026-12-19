#include "phash.h"

#include <math.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

void phash_init(PhashCtx* ctx) {
    for (int k = 0; k < 9; k++) {
        double alpha = (k == 0) ? 0.17677669529663689 : 0.25; /* sqrt(1/32) vs sqrt(2/32) */
        for (int n = 0; n < 32; n++) {
            ctx->cos_tbl[k][n] = alpha * cos(((2.0 * (double)n + 1.0) * (double)k * M_PI) / 64.0);
        }
    }
}

static void downsample_area_32x32(const uint8_t* luma, uint16_t w, uint16_t h, uint16_t stride, double out[32][32]) {
    for (int dy = 0; dy < 32; dy++) {
        uint32_t y0 = ((uint32_t)dy * h) / 32u;
        uint32_t y1 = ((uint32_t)(dy + 1) * h) / 32u;
        if (y1 <= y0) y1 = y0 + 1;
        if (y1 > h) y1 = h;

        for (int dx = 0; dx < 32; dx++) {
            uint32_t x0 = ((uint32_t)dx * w) / 32u;
            uint32_t x1 = ((uint32_t)(dx + 1) * w) / 32u;
            if (x1 <= x0) x1 = x0 + 1;
            if (x1 > w) x1 = w;

            uint32_t sum = 0;
            uint32_t cnt = 0;
            for (uint32_t y = y0; y < y1; y++) {
                const uint8_t* row = luma + (size_t)y * stride;
                for (uint32_t x = x0; x < x1; x++) {
                    sum += row[x];
                    cnt++;
                }
            }
            out[dy][dx] = (double)sum / (double)cnt;
        }
    }
}

static double median_64(double vals[64]) {
    double sorted[64];
    for (int i = 0; i < 64; i++) sorted[i] = vals[i];
    for (int i = 1; i < 64; i++) {
        double key = sorted[i];
        int j = i - 1;
        while (j >= 0 && sorted[j] > key) {
            sorted[j + 1] = sorted[j];
            j--;
        }
        sorted[j + 1] = key;
    }
    return 0.5 * (sorted[31] + sorted[32]);
}

uint64_t phash_compute_luma(const PhashCtx* ctx, const uint8_t* luma, uint16_t width, uint16_t height, uint16_t stride) {
    double blk[32][32];
    downsample_area_32x32(luma, width, height, stride, blk);

    /* Separable 32x32 DCT-II producing low-frequency u=0..8, v=0..8 */
    double row_dct[32][9];
    for (int y = 0; y < 32; y++) {
        for (int u = 0; u < 9; u++) {
            double s = 0.0;
            for (int x = 0; x < 32; x++) {
                s += blk[y][x] * ctx->cos_tbl[u][x];
            }
            row_dct[y][u] = s;
        }
    }

    double low[9][9];
    for (int v = 0; v < 9; v++) {
        for (int u = 0; u < 9; u++) {
            double s = 0.0;
            for (int y = 0; y < 32; y++) {
                s += row_dct[y][u] * ctx->cos_tbl[v][y];
            }
            low[v][u] = s;
        }
    }

    /* Extract 64 low-frequency AC coefficients (8x8 excluding DC (0,0), substituting (0,8))
       so the 64-bit hash is invariant to uniform brightness/exposure shifts. */
    double ac[64];
    int idx = 0;
    for (int v = 0; v < 8; v++) {
        for (int u = 0; u < 8; u++) {
            if (v == 0 && u == 0) {
                ac[idx++] = low[0][8];
            } else {
                ac[idx++] = low[v][u];
            }
        }
    }

    double med = median_64(ac);
    uint64_t hash = 0;
    for (int i = 0; i < 64; i++) {
        if (ac[i] > med) {
            hash |= (1ULL << i);
        }
    }
    return hash;
}

uint32_t phash_hamming(uint64_t a, uint64_t b) {
    uint64_t x = a ^ b;
    x = x - ((x >> 1) & 0x5555555555555555ULL);
    x = (x & 0x3333333333333333ULL) + ((x >> 2) & 0x3333333333333333ULL);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FULL;
    return (uint32_t)((x * 0x0101010101010101ULL) >> 56);
}
