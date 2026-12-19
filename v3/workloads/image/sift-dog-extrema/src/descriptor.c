#include "sift.h"

#define TWO_PI (2.0f * (float)M_PI)

/* Extracts normalized & quantized 128D SIFT gradient histogram descriptor (4x4 spatial x 8 orientations) */
static void extract_descriptor_128d(const SiftOctave *oct, SiftKeypoint *kp) {
    const int layer_idx = sift_clampi(kp->layer - 1, 0, SIFT_INTERVALS - 1);
    const SiftImage *mag = &oct->grad_mag[layer_idx];
    const SiftImage *ori = &oct->grad_ori[layer_idx];
    const int w = oct->width;
    const int h = oct->height;

    const int d = 4; /* 4x4 spatial subregions */
    const int n = 8; /* 8 orientation bins */
    const float hist_width = 3.0f * kp->oct_sigma;
    const int radius = (int)floorf(hist_width * 1.41421356f * (float)(d + 1) * 0.5f + 0.5f);
    const float cos_t = cosf(kp->angle);
    const float sin_t = sinf(kp->angle);
    const float inv_2w2 = -1.0f / (2.0f * ((float)d * 0.5f) * ((float)d * 0.5f));
    const float bins_per_rad = (float)n / TWO_PI;

    float hist[4][4][8];
    memset(hist, 0, sizeof(hist));

    int cx = (int)floorf(kp->oct_x + 0.5f);
    int cy = (int)floorf(kp->oct_y + 0.5f);
    int max_rad = radius < 24 ? radius : 24;

    for (int dy = -max_rad; dy <= max_rad; dy++) {
        int py = cy + dy;
        if (py < 1 || py >= h - 1) continue;
        for (int dx = -max_rad; dx <= max_rad; dx++) {
            int px = cx + dx;
            if (px < 1 || px >= w - 1) continue;

            /* Rotate offset into keypoint's canonical orientation frame */
            float rbin = ((-sin_t * (float)dx + cos_t * (float)dy) / hist_width) + (float)d * 0.5f - 0.5f;
            float cbin = ((cos_t * (float)dx + sin_t * (float)dy) / hist_width) + (float)d * 0.5f - 0.5f;

            if (rbin <= -1.0f || rbin >= (float)d || cbin <= -1.0f || cbin >= (float)d) continue;

            size_t idx = (size_t)py * (size_t)w + (size_t)px;
            float gm = mag->data[idx];
            float go = ori->data[idx] - kp->angle;
            while (go < 0.0f) go += TWO_PI;
            while (go >= TWO_PI) go -= TWO_PI;
            float obin = go * bins_per_rad;

            /* Gaussian spatial weight centered on descriptor grid */
            float dr = rbin - ((float)d * 0.5f - 0.5f);
            float dc = cbin - ((float)d * 0.5f - 0.5f);
            float weight = gm * expf((dr * dr + dc * dc) * inv_2w2);

            /* Trilinear interpolation across (rbin, cbin, obin) */
            int r0 = (int)floorf(rbin);
            int c0 = (int)floorf(cbin);
            int o0 = (int)floorf(obin);
            float drf = rbin - (float)r0;
            float dcf = cbin - (float)c0;
            float dof = obin - (float)o0;

            for (int rr = 0; rr < 2; rr++) {
                int ri = r0 + rr;
                if (ri < 0 || ri >= d) continue;
                float wr = weight * (rr == 0 ? (1.0f - drf) : drf);
                for (int cc = 0; cc < 2; cc++) {
                    int ci = c0 + cc;
                    if (ci < 0 || ci >= d) continue;
                    float wrc = wr * (cc == 0 ? (1.0f - dcf) : dcf);
                    for (int oo = 0; oo < 2; oo++) {
                        int oi = (o0 + oo) & 7;
                        float wrco = wrc * (oo == 0 ? (1.0f - dof) : dof);
                        hist[ri][ci][oi] += wrco;
                    }
                }
            }
        }
    }

    /* Flatten 128D descriptor and L2-normalize -> clamp(0.2) -> re-normalize -> quantize u8 via Relaxed SIMD */
    float vec[SIFT_DESC_DIM] __attribute__((aligned(16)));
    int pos = 0;
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            for (int o = 0; o < 8; o++) {
                vec[pos++] = hist[r][c][o];
            }
        }
    }

    /* First L2 norm via Relaxed SIMD FMA */
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < SIFT_DESC_DIM; i += 4) {
        v128_t v = wasm_v128_load(vec + i);
        acc = wasm_f32x4_relaxed_madd(v, v, acc);
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    float norm1 = sqrtf((tmp[0] + tmp[1]) + (tmp[2] + tmp[3])) + 1e-7f;
    v128_t v_inv1 = wasm_f32x4_splat(1.0f / norm1);
    v128_t v_cap = wasm_f32x4_splat(0.2f);

    /* Normalize, clamp to 0.2 (illumination invariance), and compute second L2 norm */
    v128_t acc2 = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < SIFT_DESC_DIM; i += 4) {
        v128_t v = wasm_f32x4_mul(wasm_v128_load(vec + i), v_inv1);
        v = wasm_f32x4_relaxed_min(v, v_cap);
        wasm_v128_store(vec + i, v);
        acc2 = wasm_f32x4_relaxed_madd(v, v, acc2);
    }
    wasm_v128_store(tmp, acc2);
    float norm2 = sqrtf((tmp[0] + tmp[1]) + (tmp[2] + tmp[3])) + 1e-7f;
    v128_t v_scale = wasm_f32x4_splat(512.0f / norm2);
    v128_t v_half = wasm_f32x4_splat(0.5f);
    v128_t v_255 = wasm_f32x4_splat(255.0f);
    v128_t v_zero = wasm_f32x4_splat(0.0f);

    for (int i = 0; i < SIFT_DESC_DIM; i += 4) {
        v128_t v = wasm_f32x4_relaxed_madd(wasm_v128_load(vec + i), v_scale, v_half);
        v = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(v, v_zero), v_255);
        v128_t qi = wasm_i32x4_relaxed_trunc_f32x4(v);
        kp->desc[i + 0] = (uint8_t)wasm_i32x4_extract_lane(qi, 0);
        kp->desc[i + 1] = (uint8_t)wasm_i32x4_extract_lane(qi, 1);
        kp->desc[i + 2] = (uint8_t)wasm_i32x4_extract_lane(qi, 2);
        kp->desc[i + 3] = (uint8_t)wasm_i32x4_extract_lane(qi, 3);
    }
}

void sift_assign_orientations_and_descriptors(const SiftPyramid *pyr, SiftFeatureSet *fs) {
    int base_count = fs->count;
    float hist[SIFT_ORI_BINS];
    float smooth[SIFT_ORI_BINS];

    for (int ki = 0; ki < base_count; ki++) {
        SiftKeypoint base_kp = fs->kps[ki];
        const SiftOctave *oct = &pyr->octaves[base_kp.octave];
        int layer_idx = sift_clampi(base_kp.layer - 1, 0, SIFT_INTERVALS - 1);
        const SiftImage *mag = &oct->grad_mag[layer_idx];
        const SiftImage *ori = &oct->grad_ori[layer_idx];

        float ori_sigma = 1.5f * base_kp.oct_sigma;
        int rad = (int)floorf(3.0f * ori_sigma + 0.5f);
        if (rad > 16) rad = 16;
        float inv_2s2 = -1.0f / (2.0f * ori_sigma * ori_sigma);

        memset(hist, 0, sizeof(hist));
        int cx = (int)floorf(base_kp.oct_x + 0.5f);
        int cy = (int)floorf(base_kp.oct_y + 0.5f);

        for (int dy = -rad; dy <= rad; dy++) {
            int py = cy + dy;
            if (py < 1 || py >= oct->height - 1) continue;
            for (int dx = -rad; dx <= rad; dx++) {
                int px = cx + dx;
                if (px < 1 || px >= oct->width - 1) continue;
                int r2 = dx * dx + dy * dy;
                if (r2 > rad * rad) continue;

                size_t idx = (size_t)py * (size_t)oct->width + (size_t)px;
                float w = expf((float)r2 * inv_2s2);
                float angle = ori->data[idx];
                if (angle < 0.0f) angle += TWO_PI;
                int bin = (int)floorf(angle * ((float)SIFT_ORI_BINS / TWO_PI));
                if (bin >= SIFT_ORI_BINS) bin = 0;
                hist[bin] += w * mag->data[idx];
            }
        }

        /* 6 passes of circular [1, 1, 1] / 3 smoothing */
        for (int pass = 0; pass < 6; pass++) {
            for (int b = 0; b < SIFT_ORI_BINS; b++) {
                int prev = (b + SIFT_ORI_BINS - 1) % SIFT_ORI_BINS;
                int next = (b + 1) % SIFT_ORI_BINS;
                smooth[b] = (hist[prev] + hist[b] + hist[next]) * (1.0f / 3.0f);
            }
            memcpy(hist, smooth, sizeof(hist));
        }

        float max_val = 0.0f;
        int best_bin = 0;
        for (int b = 0; b < SIFT_ORI_BINS; b++) {
            if (hist[b] > max_val) {
                max_val = hist[b];
                best_bin = b;
            }
        }

        /* Assign primary orientation & spawn secondary peaks >= 80% of max */
        float peak_thresh = 0.80f * max_val;
        bool wrote_primary = false;

        for (int b = 0; b < SIFT_ORI_BINS; b++) {
            int prev = (b + SIFT_ORI_BINS - 1) % SIFT_ORI_BINS;
            int next = (b + 1) % SIFT_ORI_BINS;
            if (hist[b] > hist[prev] && hist[b] >= hist[next] && hist[b] >= peak_thresh) {
                float denom = hist[prev] - 2.0f * hist[b] + hist[next];
                float interp = (fabsf(denom) > 1e-8f) ? (0.5f * (hist[prev] - hist[next]) / denom) : 0.0f;
                float fbin = (float)b + sift_clampf(interp, -0.5f, 0.5f);
                if (fbin < 0.0f) fbin += (float)SIFT_ORI_BINS;
                if (fbin >= (float)SIFT_ORI_BINS) fbin -= (float)SIFT_ORI_BINS;
                float angle = fbin * (TWO_PI / (float)SIFT_ORI_BINS);
                if (angle > (float)M_PI) angle -= TWO_PI;

                if (!wrote_primary) {
                    fs->kps[ki].angle = angle;
                    extract_descriptor_128d(oct, &fs->kps[ki]);
                    wrote_primary = true;
                } else if (fs->count < fs->capacity) {
                    SiftKeypoint dup = base_kp;
                    dup.angle = angle;
                    extract_descriptor_128d(oct, &dup);
                    fs->kps[fs->count++] = dup;
                }
            }
        }

        if (!wrote_primary) {
            float angle = (float)best_bin * (TWO_PI / (float)SIFT_ORI_BINS);
            if (angle > (float)M_PI) angle -= TWO_PI;
            fs->kps[ki].angle = angle;
            extract_descriptor_128d(oct, &fs->kps[ki]);
        }
    }
}

/* SIMD128 128D L2-squared distance between two quantized SIFT descriptors */
static inline uint32_t descriptor_dist_sq(const uint8_t *a, const uint8_t *b) {
    v128_t acc = wasm_i32x4_splat(0);
    for (int i = 0; i < SIFT_DESC_DIM; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);

        v128_t a_lo = wasm_u16x8_extend_low_u8x16(va);
        v128_t b_lo = wasm_u16x8_extend_low_u8x16(vb);
        v128_t d_lo = wasm_i16x8_sub(a_lo, b_lo);
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(d_lo, d_lo));

        v128_t a_hi = wasm_u16x8_extend_high_u8x16(va);
        v128_t b_hi = wasm_u16x8_extend_high_u8x16(vb);
        v128_t d_hi = wasm_i16x8_sub(a_hi, b_hi);
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(d_hi, d_hi));
    }
    return (uint32_t)(wasm_i32x4_extract_lane(acc, 0) +
                      wasm_i32x4_extract_lane(acc, 1) +
                      wasm_i32x4_extract_lane(acc, 2) +
                      wasm_i32x4_extract_lane(acc, 3));
}

/* Lowe (2004) nearest-neighbor ratio test descriptor matcher */
int sift_match_descriptors(const SiftFeatureSet *query, const SiftFeatureSet *train,
                           SiftMatch *matches, int max_matches, float ratio_thresh) {
    int n_matches = 0;
    const float r2 = ratio_thresh * ratio_thresh;

    for (int qi = 0; qi < query->count; qi++) {
        uint32_t best1 = 0xFFFFFFFFu;
        uint32_t best2 = 0xFFFFFFFFu;
        int best_idx = -1;

        for (int ti = 0; ti < train->count; ti++) {
            uint32_t d2 = descriptor_dist_sq(query->kps[qi].desc, train->kps[ti].desc);
            if (d2 < best1) {
                best2 = best1;
                best1 = d2;
                best_idx = ti;
            } else if (d2 < best2) {
                best2 = d2;
            }
        }

        if (best_idx >= 0 && best2 > 0 && (float)best1 < r2 * (float)best2) {
            if (n_matches < max_matches) {
                matches[n_matches].query_idx = qi;
                matches[n_matches].train_idx = best_idx;
                matches[n_matches].dist1_sq = best1;
                matches[n_matches].dist2_sq = best2;
                n_matches++;
            }
        }
    }
    return n_matches;
}
