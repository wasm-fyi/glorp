#include "stereo.h"
#include <wasm_simd128.h>
#include <string.h>

static void compute_census_5x5(const uint8_t *img, uint32_t *out) {
    memset(out, 0, sizeof(uint32_t) * STEREO_PIX);
    for (int y = 2; y < STEREO_H - 2; y++) {
        for (int x = 2; x < STEREO_W - 2; x++) {
            uint8_t center = img[y * STEREO_W + x];
            uint32_t bits = 0;
            uint32_t bit = 1u;
            for (int dy = -2; dy <= 2; dy++) {
                const uint8_t *row = &img[(y + dy) * STEREO_W];
                for (int dx = -2; dx <= 2; dx++) {
                    if (dx == 0 && dy == 0) continue;
                    if (row[x + dx] < center) {
                        bits |= bit;
                    }
                    bit <<= 1;
                }
            }
            out[y * STEREO_W + x] = bits;
        }
    }
}

void compute_census_and_cost(const StereoFrame *frame, SgmWorkspace *ws) {
    compute_census_5x5(frame->left, ws->census_l);
    compute_census_5x5(frame->right, ws->census_r);

    // Initialize cost volume with Census Hamming + truncated AD hybrid
    for (int y = 0; y < STEREO_H; y++) {
        int row_off = y * STEREO_W;
        for (int x = 0; x < STEREO_W; x++) {
            int p = row_off + x;
            uint32_t cl = ws->census_l[p];
            uint8_t il = frame->left[p];
            uint8_t *c_ptr = &ws->cost_vol[p * MAX_DISP];

            for (int d = 0; d < MAX_DISP; d++) {
                int rx = x - d;
                if (rx < 2 || x < 2 || x >= STEREO_W - 2 || y < 2 || y >= STEREO_H - 2) {
                    c_ptr[d] = 28;
                } else {
                    uint32_t cr = ws->census_r[row_off + rx];
                    int ham = __builtin_popcount(cl ^ cr); // 0..24
                    int ad = (int)il - (int)frame->right[row_off + rx];
                    if (ad < 0) ad = -ad;
                    if (ad > 24) ad = 24;
                    int total = ham + (ad >> 2);
                    if (total > 63) total = 63;
                    c_ptr[d] = (uint8_t)total;
                }
            }
        }
    }

    // 1D horizontal 3-tap SIMD128 smoothing across neighboring pixels to stabilize cost volume
    v128_t one = wasm_i8x16_splat(1);
    (void)one;
    for (int y = 1; y < STEREO_H - 1; y++) {
        for (int x = 1; x < STEREO_W - 1; x++) {
            int p = y * STEREO_W + x;
            uint8_t *cur = &ws->cost_vol[p * MAX_DISP];
            const uint8_t *up = &ws->cost_vol[(p - STEREO_W) * MAX_DISP];
            const uint8_t *dn = &ws->cost_vol[(p + STEREO_W) * MAX_DISP];

            for (int d = 0; d < MAX_DISP; d += 16) {
                v128_t vc = wasm_v128_load(&cur[d]);
                v128_t vu = wasm_v128_load(&up[d]);
                v128_t vd = wasm_v128_load(&dn[d]);
                v128_t avg_ud = wasm_u8x16_avgr(vu, vd);
                v128_t smoothed = wasm_u8x16_avgr(vc, avg_ud);
                wasm_v128_store(&cur[d], smoothed);
            }
        }
    }
}
