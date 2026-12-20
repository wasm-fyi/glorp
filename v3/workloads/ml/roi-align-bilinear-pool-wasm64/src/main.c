#include "glorp_shim.h"
#include "roialign.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static int verify_roialign_invariants(void) {
    /* 1. Linear ramp invariance: f(y,x) = 0.3*x + 0.7*y on 16x16 map */
    uint32_t h = 16, w = 16, c = 1;
    float *feat = (float *)glorp_malloc(h * w * sizeof(float));
    float *out = (float *)glorp_malloc(7 * 7 * sizeof(float));
    if (!feat || !out) return 0;

    for (uint32_t y = 0; y < h; y++) {
        for (uint32_t x = 0; x < w; x++) {
            feat[y * w + x] = 0.3f * (float)x + 0.7f * (float)y;
        }
    }

    /* Aligned box covering [2.25, 11.75] x [1.5, 12.5] at spatial_scale=1.0 */
    RoiBox box = { 0, 2.25f + 0.5f, 1.5f + 0.5f, 11.75f + 0.5f, 12.5f + 0.5f };
    roi_align_forward(feat, c, h, w, &box, 1, 1.0f, 7, 7, 2, 1, out);

    /* Center bin (3, 3) corresponds to center of box: x = 7.0, y = 7.0 */
    float expected_center = 0.3f * 7.0f + 0.7f * 7.0f;
    if (fabsf(out[3 * 7 + 3] - expected_center) > 1e-4f) {
        return 0;
    }

    /* 2. Forward-backward adjointness test: <RoIAlign(X), dY> == <X, RoIAlign_bwd(dY)> */
    float *dy = (float *)glorp_malloc(7 * 7 * sizeof(float));
    float *dx = (float *)glorp_calloc(h * w, sizeof(float));
    if (!dy || !dx) return 0;
    for (uint32_t i = 0; i < 49; i++) {
        dy[i] = ((float)(i % 11) - 5.0f) * 0.25f;
    }
    roi_align_backward(dy, c, h, w, &box, 1, 1.0f, 7, 7, 2, 1, dx);

    double lhs = 0.0, rhs = 0.0;
    for (uint32_t i = 0; i < 49; i++) lhs += (double)out[i] * (double)dy[i];
    for (uint32_t i = 0; i < h * w; i++) rhs += (double)feat[i] * (double)dx[i];
    if (fabs(lhs - rhs) > 1e-3) {
        return 0;
    }

    glorp_free(dx);
    glorp_free(dy);
    glorp_free(out);
    glorp_free(feat);
    return 1;
}

static uint64_t hash_quantized(const float *buf, uint32_t count, uint64_t seed) {
    int32_t *q = (int32_t *)glorp_malloc(count * sizeof(int32_t));
    if (!q) return 0;
    for (uint32_t i = 0; i < count; i++) {
        float v = buf[i];
        if (v > 128.0f) v = 128.0f;
        if (v < -128.0f) v = -128.0f;
        q[i] = (int32_t)(v * 65536.0f + (v >= 0.0f ? 0.5f : -0.5f));
    }
    uint64_t h = XXH64(q, (size_t)count * sizeof(int32_t), seed);
    glorp_free(q);
    return h;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_roialign_invariants()) {
        return 0xDEAD0001ULL;
    }

    const uint32_t batch = 2u;
    const uint32_t channels = 24u;
    const uint32_t feat_h = 48u;
    const uint32_t feat_w = 48u;
    const uint32_t num_rois = 48u;
    const float spatial_scale = 0.25f; /* FPN P3 stride=4 */

    uint32_t feat_elems = batch * channels * feat_h * feat_w;
    float *features = (float *)glorp_malloc(feat_elems * sizeof(float));
    float *grad_feat = (float *)glorp_calloc(feat_elems, sizeof(float));
    RoiBox *rois = (RoiBox *)glorp_malloc(num_rois * sizeof(RoiBox));
    float *out_7x7 = (float *)glorp_malloc(num_rois * channels * 7u * 7u * sizeof(float));
    float *out_14x14 = (float *)glorp_malloc(num_rois * channels * 14u * 14u * sizeof(float));
    if (!features || !grad_feat || !rois || !out_7x7 || !out_14x14) {
        return 0xDEAD0002ULL;
    }

    uint64_t rng = 0x93A2B1C0D4E5F607ULL;
    for (uint32_t b = 0; b < batch; b++) {
        for (uint32_t c = 0; c < channels; c++) {
            for (uint32_t y = 0; y < feat_h; y++) {
                for (uint32_t x = 0; x < feat_w; x++) {
                    float wave = sinf(0.18f * (float)x + 0.13f * (float)c) *
                                 cosf(0.15f * (float)y - 0.07f * (float)b);
                    float noise = ((float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f - 0.5f) * 0.2f;
                    uint32_t idx = ((b * channels + c) * feat_h + y) * feat_w + x;
                    features[idx] = wave + noise;
                }
            }
        }
    }

    for (uint32_t r = 0; r < num_rois; r++) {
        float u0 = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        float u1 = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        float u2 = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        float u3 = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        float x1 = u0 * 140.0f - 4.0f;
        float y1 = u1 * 140.0f - 4.0f;
        float bw = 12.0f + u2 * 64.0f;
        float bh = 12.0f + u3 * 64.0f;
        rois[r].batch_idx = r % batch;
        rois[r].x1 = x1;
        rois[r].y1 = y1;
        rois[r].x2 = x1 + bw;
        rois[r].y2 = y1 + bh;
    }

    /* Detection head 7x7 (sampling_ratio = 2, aligned = 1) */
    roi_align_forward(features, channels, feat_h, feat_w, rois, num_rois,
                      spatial_scale, 7u, 7u, 2, 1, out_7x7);

    /* Mask R-CNN head 14x14 (adaptive sampling_ratio = 0, aligned = 1) */
    roi_align_forward(features, channels, feat_h, feat_w, rois, num_rois,
                      spatial_scale, 14u, 14u, 0, 1, out_14x14);

    /* Backward pass from 7x7 pooled features */
    roi_align_backward(out_7x7, channels, feat_h, feat_w, rois, num_rois,
                       spatial_scale, 7u, 7u, 2, 1, grad_feat);

    uint64_t h1 = hash_quantized(out_7x7, num_rois * channels * 49u, 0x123456789ABCDEF0ULL);
    uint64_t h2 = hash_quantized(out_14x14, num_rois * channels * 196u, h1);
    uint64_t h3 = hash_quantized(grad_feat, feat_elems, h2);
    return h3;
}
