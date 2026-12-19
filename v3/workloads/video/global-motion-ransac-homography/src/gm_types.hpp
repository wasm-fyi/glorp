#ifndef GM_TYPES_HPP
#define GM_TYPES_HPP

#include <stdint.h>
#include <stddef.h>

constexpr int GM_W = 128;
constexpr int GM_H = 128;
constexpr int GM_PIXELS = GM_W * GM_H;
constexpr int MAX_KEYPOINTS = 320;
constexpr int MAX_MATCHES = 256;

struct Keypoint {
    int16_t x;
    int16_t y;
    float score;
    float cos_a;
    float sin_a;
    uint64_t desc[4]; // 256-bit rotated BRIEF (ORB) descriptor
};

struct FeatureMatch {
    uint16_t idx0;
    uint16_t idx1;
    float x0;
    float y0;
    float x1;
    float y1;
    uint32_t dist;
};

struct Homography {
    double h[9];
    int inliers;
    double mean_err;
};

int extract_orb_features(const uint8_t *img, Keypoint *out_kps, int max_kps);
int match_orb_features(
    const Keypoint *kps0, int n0,
    const Keypoint *kps1, int n1,
    FeatureMatch *out_matches, int max_matches);

Homography estimate_homography_ransac(
    const FeatureMatch *matches,
    int n_matches,
    uint8_t *inlier_mask,
    int max_trials);

#endif
