#include "gm_types.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static inline int round_f(float v) {
    return (int)(v >= 0.0f ? v + 0.5f : v - 0.5f);
}

static inline int64_t round_d64(double v) {
    return (int64_t)(v >= 0.0 ? v + 0.5 : v - 0.5);
}

static uint8_t sample_scene(float x, float y) {
    // Rich multi-scale corner-rich synthetic pattern (checker + rotated sinusoids + grid)
    float v = 128.0f
        + 48.0f * sinf(x * 0.24f) * cosf(y * 0.22f)
        + 36.0f * cosf((x * 0.7f - y * 0.5f) * 0.35f)
        + 24.0f * sinf((x + y) * 0.55f);
    int ix = (int)floorf(x * 0.18f);
    int iy = (int)floorf(y * 0.18f);
    if ((ix ^ iy) & 1) v += 28.0f;
    else v -= 24.0f;

    int p = round_f(v);
    if (p < 8) p = 8;
    if (p > 248) p = 248;
    return (uint8_t)p;
}

static void synth_frame_pair(uint8_t *img0, uint8_t *img1, int pair_idx) {
    // Ground-truth projective camera homography parameters
    float angle = 0.04f + 0.025f * (float)pair_idx;
    float scale = 1.0f + 0.03f * (float)(pair_idx + 1);
    float tx = 4.5f - 2.0f * (float)pair_idx;
    float ty = 3.2f + 1.5f * (float)pair_idx;
    float p1 = 0.00025f * (float)(pair_idx + 1);
    float p2 = -0.00018f * (float)(pair_idx + 1);

    float ca = cosf(angle) / scale;
    float sa = sinf(angle) / scale;
    float cx = 64.0f, cy = 64.0f;

    for (int y = 0; y < GM_H; y++) {
        for (int x = 0; x < GM_W; x++) {
            img0[y * GM_W + x] = sample_scene((float)x, (float)y);

            // Inverse projective warp from frame 1 back to frame 0
            float ux = (float)x - cx - tx;
            float uy = (float)y - cy - ty;
            float w = 1.0f + p1 * ux + p2 * uy;
            float wx = cx + (ca * ux + sa * uy) / w;
            float wy = cy + (-sa * ux + ca * uy) / w;
            img1[y * GM_W + x] = sample_scene(wx, wy);
        }
    }

    // Add 2 moving foreground outlier boxes (violating global camera homography)
    for (int y = 0; y < 26; y++) {
        for (int x = 0; x < 26; x++) {
            uint8_t fg = (uint8_t)((((x >> 2) ^ (y >> 2)) & 1) ? 235 : 22);
            img0[(22 + y) * GM_W + (22 + x)] = fg;
            img1[(36 + y) * GM_W + (16 + x)] = fg; // moved sharply opposite camera motion
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *img0 = (uint8_t *)glorp_malloc(GM_PIXELS);
    uint8_t *img1 = (uint8_t *)glorp_malloc(GM_PIXELS);
    Keypoint *kps0 = (Keypoint *)glorp_malloc(MAX_KEYPOINTS * sizeof(Keypoint));
    Keypoint *kps1 = (Keypoint *)glorp_malloc(MAX_KEYPOINTS * sizeof(Keypoint));
    FeatureMatch *matches = (FeatureMatch *)glorp_malloc(MAX_MATCHES * sizeof(FeatureMatch));
    uint8_t *inliers = (uint8_t *)glorp_malloc(MAX_MATCHES);

    uint64_t digest = glorp_fnv1a64_init();

    for (int pair = 0; pair < 3; pair++) {
        synth_frame_pair(img0, img1, pair);

        int n0 = extract_orb_features(img0, kps0, MAX_KEYPOINTS);
        int n1 = extract_orb_features(img1, kps1, MAX_KEYPOINTS);
        int nm = match_orb_features(kps0, n0, kps1, n1, matches, MAX_MATCHES);

        Homography H = estimate_homography_ransac(matches, nm, inliers, 350);

        digest = glorp_fnv1a64_u64(digest, (uint64_t)n0);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)n1);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)nm);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)H.inliers);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)round_d64(H.mean_err * 10000.0));

        int64_t hq[9];
        for (int k = 0; k < 9; k++) {
            hq[k] = round_d64(H.h[k] * 1000000.0);
        }
        digest = glorp_fnv1a64_u64(digest, XXH64(hq, sizeof(hq), (uint64_t)(pair + 1)));
        digest = glorp_fnv1a64_u64(digest, XXH64(inliers, (size_t)nm, (uint64_t)(pair + 100)));
    }

    return digest;
}
