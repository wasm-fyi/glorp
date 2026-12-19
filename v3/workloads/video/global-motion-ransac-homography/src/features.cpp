#include "gm_types.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

// 16-pixel Bresenham circle of radius 3 for FAST-9
static constexpr int kCircleDx[16] = {
     0,  1,  2,  3,  3,  3,  2,  1,
     0, -1, -2, -3, -3, -3, -2, -1
};
static constexpr int kCircleDy[16] = {
    -3, -3, -2, -1,  0,  1,  2,  3,
     3,  3,  2,  1,  0, -1, -2, -3
};

static inline int round_i32(float v) {
    return (int)(v >= 0.0f ? v + 0.5f : v - 0.5f);
}

static inline int clamp_coord(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static bool fast9_check(const uint8_t *img, int x, int y, int thresh, int *out_arc_score) {
    const int c = img[y * GM_W + x];
    const int hi = c + thresh;
    const int lo = c - thresh;

    // Quick cardinal rejection test (indices 0, 4, 8, 12)
    int n_hi = 0, n_lo = 0;
    for (int q = 0; q < 16; q += 4) {
        int v = img[(y + kCircleDy[q]) * GM_W + (x + kCircleDx[q])];
        if (v > hi) n_hi++;
        if (v < lo) n_lo++;
    }
    if (n_hi < 3 && n_lo < 3) return false;

    uint32_t mask_hi = 0;
    uint32_t mask_lo = 0;
    int sum_diff = 0;
    for (int k = 0; k < 16; k++) {
        int v = img[(y + kCircleDy[k]) * GM_W + (x + kCircleDx[k])];
        if (v > hi) {
            mask_hi |= (1u << k) | (1u << (k + 16));
            sum_diff += (v - hi);
        } else if (v < lo) {
            mask_lo |= (1u << k) | (1u << (k + 16));
            sum_diff += (lo - v);
        }
    }

    bool found = false;
    for (int start = 0; start < 16; start++) {
        if (((mask_hi >> start) & 0x1FFu) == 0x1FFu || ((mask_lo >> start) & 0x1FFu) == 0x1FFu) {
            found = true;
            break;
        }
    }
    if (!found) return false;
    *out_arc_score = sum_diff;
    return true;
}

static float harris_score(const uint8_t *img, int x, int y) {
    float sxx = 0.0f, syy = 0.0f, sxy = 0.0f;
    for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
            int px = x + dx;
            int py = y + dy;
            float gx = 0.5f * ((float)img[py * GM_W + (px + 1)] - (float)img[py * GM_W + (px - 1)]);
            float gy = 0.5f * ((float)img[(py + 1) * GM_W + px] - (float)img[(py - 1) * GM_W + px]);
            sxx += gx * gx;
            syy += gy * gy;
            sxy += gx * gy;
        }
    }
    float det = sxx * syy - sxy * sxy;
    float tr = sxx + syy;
    return det - 0.04f * tr * tr;
}

static inline float smoothed_sample(const uint8_t *img, int x, int y) {
    x = clamp_coord(x, 1, GM_W - 2);
    y = clamp_coord(y, 1, GM_H - 2);
    int r0 = (y - 1) * GM_W + x;
    int r1 = y * GM_W + x;
    int r2 = (y + 1) * GM_W + x;
    int s = img[r0 - 1] + 2 * img[r0] + img[r0 + 1]
          + 2 * img[r1 - 1] + 4 * img[r1] + 2 * img[r1 + 1]
          + img[r2 - 1] + 2 * img[r2] + img[r2 + 1];
    return (float)s * (1.0f / 16.0f);
}

int extract_orb_features(const uint8_t *img, Keypoint *out_kps, int max_kps) {
    float *score_map = (float *)glorp_malloc((size_t)GM_PIXELS * sizeof(float));
    memset(score_map, 0, (size_t)GM_PIXELS * sizeof(float));

    const int margin = 10;
    for (int y = margin; y < GM_H - margin; y++) {
        for (int x = margin; x < GM_W - margin; x++) {
            int arc_s = 0;
            if (fast9_check(img, x, y, 16, &arc_s)) {
                float hs = harris_score(img, x, y);
                if (hs > 100.0f) {
                    score_map[y * GM_W + x] = hs + (float)arc_s * 10.0f;
                }
            }
        }
    }

    // 5x5 Non-Maximum Suppression + collect candidates
    Keypoint *cands = (Keypoint *)glorp_malloc((size_t)1024 * sizeof(Keypoint));
    int n_cands = 0;

    for (int y = margin; y < GM_H - margin; y++) {
        for (int x = margin; x < GM_W - margin; x++) {
            float sc = score_map[y * GM_W + x];
            if (sc <= 0.0f) continue;

            bool is_max = true;
            for (int dy = -2; dy <= 2 && is_max; dy++) {
                for (int dx = -2; dx <= 2; dx++) {
                    if (dx == 0 && dy == 0) continue;
                    if (score_map[(y + dy) * GM_W + (x + dx)] > sc) {
                        is_max = false;
                        break;
                    }
                }
            }
            if (!is_max) continue;

            if (n_cands < 1024) {
                cands[n_cands].x = (int16_t)x;
                cands[n_cands].y = (int16_t)y;
                cands[n_cands].score = sc;
                n_cands++;
            }
        }
    }

    // Partial selection sort top `max_kps` by Harris+FAST score
    int keep = n_cands < max_kps ? n_cands : max_kps;
    for (int i = 0; i < keep; i++) {
        int best = i;
        for (int j = i + 1; j < n_cands; j++) {
            if (cands[j].score > cands[best].score) best = j;
        }
        if (best != i) {
            Keypoint tmp = cands[i];
            cands[i] = cands[best];
            cands[best] = tmp;
        }
    }

    // Deterministic 256-bit rBRIEF sampling pattern offsets inside [-8..8]
    uint64_t pat_rng = 0x0EB1202655AA1234ULL;
    int8_t pat_x0[256], pat_y0[256], pat_x1[256], pat_y1[256];
    for (int b = 0; b < 256; b++) {
        uint64_t r = glorp_splitmix64(&pat_rng);
        pat_x0[b] = (int8_t)((int)(r & 15) - 7);
        pat_y0[b] = (int8_t)((int)((r >> 8) & 15) - 7);
        pat_x1[b] = (int8_t)((int)((r >> 16) & 15) - 7);
        pat_y1[b] = (int8_t)((int)((r >> 24) & 15) - 7);
    }

    // Intensity centroid orientation & steered 256-bit rBRIEF descriptor
    for (int i = 0; i < keep; i++) {
        int kx = cands[i].x;
        int ky = cands[i].y;

        float m10 = 0.0f, m01 = 0.0f;
        for (int dy = -5; dy <= 5; dy++) {
            for (int dx = -5; dx <= 5; dx++) {
                if (dx * dx + dy * dy <= 27) {
                    float val = (float)img[(ky + dy) * GM_W + (kx + dx)];
                    m10 += (float)dx * val;
                    m01 += (float)dy * val;
                }
            }
        }
        float norm = sqrtf(m10 * m10 + m01 * m01);
        float ca = (norm > 1e-3f) ? (m10 / norm) : 1.0f;
        float sa = (norm > 1e-3f) ? (m01 / norm) : 0.0f;

        cands[i].cos_a = ca;
        cands[i].sin_a = sa;
        cands[i].desc[0] = 0;
        cands[i].desc[1] = 0;
        cands[i].desc[2] = 0;
        cands[i].desc[3] = 0;

        for (int b = 0; b < 256; b++) {
            int rx0 = kx + round_i32((float)pat_x0[b] * ca - (float)pat_y0[b] * sa);
            int ry0 = ky + round_i32((float)pat_x0[b] * sa + (float)pat_y0[b] * ca);
            int rx1 = kx + round_i32((float)pat_x1[b] * ca - (float)pat_y1[b] * sa);
            int ry1 = ky + round_i32((float)pat_x1[b] * sa + (float)pat_y1[b] * ca);

            float p0 = smoothed_sample(img, rx0, ry0);
            float p1 = smoothed_sample(img, rx1, ry1);
            if (p0 < p1) {
                cands[i].desc[b >> 6] |= (1ULL << (b & 63));
            }
        }
        out_kps[i] = cands[i];
    }

    return keep;
}

static inline uint32_t hamming256(const uint64_t a[4], const uint64_t b[4]) {
    return (uint32_t)(
        __builtin_popcountll(a[0] ^ b[0]) +
        __builtin_popcountll(a[1] ^ b[1]) +
        __builtin_popcountll(a[2] ^ b[2]) +
        __builtin_popcountll(a[3] ^ b[3]));
}

int match_orb_features(
    const Keypoint *kps0, int n0,
    const Keypoint *kps1, int n1,
    FeatureMatch *out_matches, int max_matches)
{
    int count = 0;
    for (int i = 0; i < n0 && count < max_matches; i++) {
        uint32_t best_d = 257;
        uint32_t second_d = 257;
        int best_j = -1;

        for (int j = 0; j < n1; j++) {
            // Spatial search window gating (camera motion <= 32px)
            int dx = (int)kps1[j].x - (int)kps0[i].x;
            int dy = (int)kps1[j].y - (int)kps0[i].y;
            if (dx * dx + dy * dy > 36 * 36) continue;

            uint32_t d = hamming256(kps0[i].desc, kps1[j].desc);
            if (d < best_d) {
                second_d = best_d;
                best_d = d;
                best_j = j;
            } else if (d < second_d) {
                second_d = d;
            }
        }

        if (best_j >= 0 && best_d <= 72 && (best_d * 100u <= second_d * 88u || second_d > 200)) {
            out_matches[count].idx0 = (uint16_t)i;
            out_matches[count].idx1 = (uint16_t)best_j;
            out_matches[count].x0 = (float)kps0[i].x;
            out_matches[count].y0 = (float)kps0[i].y;
            out_matches[count].x1 = (float)kps1[best_j].x;
            out_matches[count].y1 = (float)kps1[best_j].y;
            out_matches[count].dist = best_d;
            count++;
        }
    }
    return count;
}
