module ransac;

import types;
import dlt;

struct RansacResult {
    types::Mat3 h;
    uint inlier_count;
    uint trials_run;
    float mean_inlier_err;
}

fn float tri_area2(types::Point2f a, types::Point2f b, types::Point2f c) @inline {
    float area2 = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    return types::fabs_f(area2);
}

fn bool is_non_collinear_quad(types::Point2f* p) {
    if (tri_area2(p[0], p[1], p[2]) < 32.0f) return false;
    if (tri_area2(p[0], p[1], p[3]) < 32.0f) return false;
    if (tri_area2(p[0], p[2], p[3]) < 32.0f) return false;
    if (tri_area2(p[1], p[2], p[3]) < 32.0f) return false;
    return true;
}

fn void generate_correspondences(
    uint scene_id,
    types::Mat3* gt_h,
    types::MatchPair* pairs
) {
    if (scene_id == 0) {
        // Keystone perspective tilt + slight rotation + translation
        gt_h.m[0] = 0.92;    gt_h.m[1] = -0.14;   gt_h.m[2] = 14.0;
        gt_h.m[3] = 0.11;    gt_h.m[4] = 0.89;    gt_h.m[5] = 6.5;
        gt_h.m[6] = 0.0012;  gt_h.m[7] = -0.0009; gt_h.m[8] = 1.0;
    } else {
        // Scale + rotation + stronger perspective foreshortening
        gt_h.m[0] = 0.84;    gt_h.m[1] = 0.22;    gt_h.m[2] = -4.0;
        gt_h.m[3] = -0.19;   gt_h.m[4] = 0.86;    gt_h.m[5] = 18.0;
        gt_h.m[6] = -0.0008; gt_h.m[7] = 0.0014;  gt_h.m[8] = 1.0;
    }

    uint rng = 0xA539F103u ^ (scene_id * 0x9E3779B9u);

    for (uint i = 0; i < types::NUM_MATCHES; i++) {
        float sx = 12.0f + (float)(types::splitmix32(&rng) % 10400u) * 0.01f;
        float sy = 12.0f + (float)(types::splitmix32(&rng) % 10400u) * 0.01f;
        pairs[i].src.x = sx;
        pairs[i].src.y = sy;

        if (i < types::NUM_INLIERS_GT) {
            double denom = gt_h.m[6] * (double)sx + gt_h.m[7] * (double)sy + gt_h.m[8];
            double dx = (gt_h.m[0] * (double)sx + gt_h.m[1] * (double)sy + gt_h.m[2]) / denom;
            double dy = (gt_h.m[3] * (double)sx + gt_h.m[4] * (double)sy + gt_h.m[5]) / denom;

            // Deterministic subpixel localization jitter in [-0.45, +0.45] px
            float jx = ((float)(types::splitmix32(&rng) % 900u) - 450.0f) * 0.001f;
            float jy = ((float)(types::splitmix32(&rng) % 900u) - 450.0f) * 0.001f;
            pairs[i].dst.x = (float)dx + jx;
            pairs[i].dst.y = (float)dy + jy;
            pairs[i].is_gt_inlier = 1;
        } else {
            // Gross outlier correspondence
            pairs[i].dst.x = 4.0f + (float)(types::splitmix32(&rng) % 12000u) * 0.01f;
            pairs[i].dst.y = 4.0f + (float)(types::splitmix32(&rng) % 12000u) * 0.01f;
            pairs[i].is_gt_inlier = 0;
        }
    }
}

// SIMD128 batched scoring of 4 correspondence transfer errors at once.
fn uint count_inliers_simd(
    types::MatchPair* pairs,
    uint n,
    types::Mat3* h,
    float thresh_sq
) {
    types::Vec4f vh00 = (float)h.m[0];
    types::Vec4f vh01 = (float)h.m[1];
    types::Vec4f vh02 = (float)h.m[2];
    types::Vec4f vh10 = (float)h.m[3];
    types::Vec4f vh11 = (float)h.m[4];
    types::Vec4f vh12 = (float)h.m[5];
    types::Vec4f vh20 = (float)h.m[6];
    types::Vec4f vh21 = (float)h.m[7];
    types::Vec4f vh22 = (float)h.m[8];

    uint inliers = 0;
    for (uint i = 0; i + 4 <= n; i += 4) {
        types::Vec4f sx = { pairs[i].src.x, pairs[i + 1].src.x, pairs[i + 2].src.x, pairs[i + 3].src.x };
        types::Vec4f sy = { pairs[i].src.y, pairs[i + 1].src.y, pairs[i + 2].src.y, pairs[i + 3].src.y };
        types::Vec4f dx = { pairs[i].dst.x, pairs[i + 1].dst.x, pairs[i + 2].dst.x, pairs[i + 3].dst.x };
        types::Vec4f dy = { pairs[i].dst.y, pairs[i + 1].dst.y, pairs[i + 2].dst.y, pairs[i + 3].dst.y };

        types::Vec4f w = vh20 * sx + vh21 * sy + vh22;
        types::Vec4f px = (vh00 * sx + vh01 * sy + vh02) / w;
        types::Vec4f py = (vh10 * sx + vh11 * sy + vh12) / w;

        types::Vec4f ex = px - dx;
        types::Vec4f ey = py - dy;
        types::Vec4f err2 = ex * ex + ey * ey;

        for (uint k = 0; k < 4; k++) {
            float wi = w[k];
            if (types::fabs_f(wi) > 1.0e-4f && err2[k] < thresh_sq) {
                inliers++;
            }
        }
    }
    return inliers;
}

fn bool estimate_homography_ransac(
    uint scene_id,
    types::MatchPair* pairs,
    uint n,
    float thresh_px,
    RansacResult* res
) {
    uint rng = 0x517CC1B7u ^ (scene_id * 0x85EBCA6Bu);
    float thresh_sq = thresh_px * thresh_px;

    types::Mat3 best_h;
    uint best_inliers = 0;
    uint trials = 0;
    uint max_trials = 180;

    types::Point2f[4] s4;
    types::Point2f[4] d4;

    while (trials < max_trials) {
        trials++;
        uint[4] idx;
        for (uint k = 0; k < 4; k++) {
            uint cand;
            bool dup;
            do {
                cand = types::splitmix32(&rng) % n;
                dup = false;
                for (uint j = 0; j < k; j++) {
                    if (idx[j] == cand) { dup = true; break; }
                }
            } while (dup);
            idx[k] = cand;
            s4[k] = pairs[cand].src;
            d4[k] = pairs[cand].dst;
        }

        if (!is_non_collinear_quad(&s4[0]) || !is_non_collinear_quad(&d4[0])) {
            continue;
        }

        types::Mat3 h_cand;
        if (!dlt::solve_normalized_dlt(&s4[0], &d4[0], 4, &h_cand)) {
            continue;
        }

        uint cnt = count_inliers_simd(pairs, n, &h_cand, thresh_sq);
        if (cnt > best_inliers) {
            best_inliers = cnt;
            best_h = h_cand;
            // Adaptive early stopping once strong consensus (>= 110 inliers) + sufficient exploration
            if (best_inliers >= 112 && trials >= 48) {
                break;
            }
        }
    }

    if (best_inliers < 8) return false;

    // Refit H over all consensus inliers using normalized N-point DLT
    types::Point2f[types::NUM_MATCHES] in_src;
    types::Point2f[types::NUM_MATCHES] in_dst;
    uint m_cnt = 0;
    for (uint i = 0; i < n; i++) {
        double w = best_h.m[6] * (double)pairs[i].src.x + best_h.m[7] * (double)pairs[i].src.y + best_h.m[8];
        if (types::fabs_d(w) < 1.0e-5) continue;
        double px = (best_h.m[0] * (double)pairs[i].src.x + best_h.m[1] * (double)pairs[i].src.y + best_h.m[2]) / w;
        double py = (best_h.m[3] * (double)pairs[i].src.x + best_h.m[4] * (double)pairs[i].src.y + best_h.m[5]) / w;
        double ex = px - (double)pairs[i].dst.x;
        double ey = py - (double)pairs[i].dst.y;
        if (ex * ex + ey * ey < (double)thresh_sq) {
            in_src[m_cnt] = pairs[i].src;
            in_dst[m_cnt] = pairs[i].dst;
            m_cnt++;
        }
    }

    types::Mat3 refined_h;
    if (m_cnt >= 4 && dlt::solve_normalized_dlt(&in_src[0], &in_dst[0], m_cnt, &refined_h)) {
        res.h = refined_h;
    } else {
        res.h = best_h;
    }

    // Recompute final inlier count & mean transfer error
    uint final_inliers = 0;
    double err_sum = 0.0;
    for (uint i = 0; i < n; i++) {
        double w = res.h.m[6] * (double)pairs[i].src.x + res.h.m[7] * (double)pairs[i].src.y + res.h.m[8];
        if (types::fabs_d(w) < 1.0e-5) continue;
        double px = (res.h.m[0] * (double)pairs[i].src.x + res.h.m[1] * (double)pairs[i].src.y + res.h.m[2]) / w;
        double py = (res.h.m[3] * (double)pairs[i].src.x + res.h.m[4] * (double)pairs[i].src.y + res.h.m[5]) / w;
        double ex = px - (double)pairs[i].dst.x;
        double ey = py - (double)pairs[i].dst.y;
        double e2 = ex * ex + ey * ey;
        if (e2 < (double)thresh_sq) {
            final_inliers++;
            err_sum += types::sqrt_d(e2);
        }
    }

    res.inlier_count = final_inliers;
    res.trials_run = trials;
    res.mean_inlier_err = final_inliers > 0 ? (float)(err_sum / (double)final_inliers) : 999.0f;
    return true;
}
