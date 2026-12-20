#include "obb.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline float rand_f32(uint64_t *rng) {
    return (float)(glorp_splitmix64(rng) >> 40) * (1.0f / 16777216.0f);
}

void generate_detection_scene(
    uint64_t seed,
    ObbBox *gt_boxes,
    int32_t num_gt,
    ObbBox *cand_boxes,
    int32_t num_cands
) {
    uint64_t rng = seed;

    for (int32_t g = 0; g < num_gt; g++) {
        gt_boxes[g].cx = 40.0f + rand_f32(&rng) * 944.0f;
        gt_boxes[g].cy = 40.0f + rand_f32(&rng) * 944.0f;
        gt_boxes[g].w = 24.0f + rand_f32(&rng) * 96.0f;
        gt_boxes[g].h = 18.0f + rand_f32(&rng) * 72.0f;
        /* Mix axis-aligned (every 4th GT) and oriented boxes */
        gt_boxes[g].angle = ((g & 3) == 0) ? 0.0f : (rand_f32(&rng) * 3.14159265f - 1.57079633f);
        gt_boxes[g].score = 1.0f;
        gt_boxes[g].class_id = g % NUM_CLASSES;
        obb_prepare(&gt_boxes[g]);
    }

    for (int32_t i = 0; i < num_cands; i++) {
        if (i < num_gt * 10) {
            /* Clustered proposals around each ground truth box */
            int32_t g = i % num_gt;
            int32_t rank = i / num_gt;
            float jitter = (rank == 0) ? 0.04f : (0.08f + 0.04f * (float)rank);
            cand_boxes[i].cx = gt_boxes[g].cx + (rand_f32(&rng) * 2.0f - 1.0f) * gt_boxes[g].w * jitter;
            cand_boxes[i].cy = gt_boxes[g].cy + (rand_f32(&rng) * 2.0f - 1.0f) * gt_boxes[g].h * jitter;
            cand_boxes[i].w = gt_boxes[g].w * (1.0f + (rand_f32(&rng) * 2.0f - 1.0f) * jitter);
            cand_boxes[i].h = gt_boxes[g].h * (1.0f + (rand_f32(&rng) * 2.0f - 1.0f) * jitter);
            cand_boxes[i].angle = gt_boxes[g].angle == 0.0f && (rank & 1) == 0
                ? 0.0f
                : gt_boxes[g].angle + (rand_f32(&rng) * 2.0f - 1.0f) * 0.18f;
            float base_s = 0.96f - 0.07f * (float)rank;
            cand_boxes[i].score = base_s + (rand_f32(&rng) - 0.5f) * 0.08f;
            if (cand_boxes[i].score > 0.99f) cand_boxes[i].score = 0.99f;
            if (cand_boxes[i].score < 0.12f) cand_boxes[i].score = 0.12f;
            /* Occasionally emit wrong-class overlapping box to exercise class-aware NMS */
            cand_boxes[i].class_id = (rank == 7) ? ((gt_boxes[g].class_id + 1) % NUM_CLASSES) : gt_boxes[g].class_id;
        } else {
            /* Background clutter false positives */
            cand_boxes[i].cx = 30.0f + rand_f32(&rng) * 964.0f;
            cand_boxes[i].cy = 30.0f + rand_f32(&rng) * 964.0f;
            cand_boxes[i].w = 18.0f + rand_f32(&rng) * 80.0f;
            cand_boxes[i].h = 16.0f + rand_f32(&rng) * 64.0f;
            cand_boxes[i].angle = rand_f32(&rng) * 3.14159265f - 1.57079633f;
            cand_boxes[i].score = 0.08f + rand_f32(&rng) * 0.42f;
            cand_boxes[i].class_id = (int32_t)(glorp_splitmix64(&rng) % NUM_CLASSES);
        }
        obb_prepare(&cand_boxes[i]);
    }
}

static void sort_indices_by_score(int32_t *order, const float *scores, int32_t n) {
    /* Deterministic insertion + shell sort descending by score, tie-break ascending index */
    static const int32_t gaps[] = { 139, 57, 23, 10, 4, 1 };
    for (int g = 0; g < 6; g++) {
        int32_t gap = gaps[g];
        for (int32_t i = gap; i < n; i++) {
            int32_t idx = order[i];
            float s = scores[idx];
            int32_t j = i;
            while (j >= gap) {
                int32_t prev = order[j - gap];
                float ps = scores[prev];
                if (ps > s || (ps == s && prev < idx)) {
                    break;
                }
                order[j] = prev;
                j -= gap;
            }
            order[j] = idx;
        }
    }
}

void run_hard_nms(
    const ObbBox *boxes,
    int32_t n,
    float iou_thresh,
    bool class_aware,
    NmsOutput *out
) {
    int32_t *order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    float *scores = (float *)glorp_malloc((size_t)n * sizeof(float));
    uint8_t *suppressed = (uint8_t *)glorp_calloc((size_t)n, sizeof(uint8_t));

    for (int32_t i = 0; i < n; i++) {
        order[i] = i;
        scores[i] = boxes[i].score;
    }
    sort_indices_by_score(order, scores, n);

    int32_t kept = 0;
    for (int32_t i = 0; i < n; i++) {
        int32_t idx = order[i];
        if (suppressed[idx]) continue;

        out->kept_indices[kept] = idx;
        out->kept_scores[kept] = boxes[idx].score;
        kept++;

        const ObbBox *ref = &boxes[idx];
        for (int32_t j = i + 1; j < n; j++) {
            int32_t cand = order[j];
            if (suppressed[cand]) continue;
            if (class_aware && boxes[cand].class_id != ref->class_id) continue;
            float iou = obb_polygon_iou(ref, &boxes[cand]);
            if (iou > iou_thresh) {
                suppressed[cand] = 1;
            }
        }
    }
    out->count = kept;
}

void run_soft_nms_gaussian(
    const ObbBox *boxes,
    int32_t n,
    float sigma,
    float score_thresh,
    NmsOutput *out
) {
    int32_t *order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    float *scores = (float *)glorp_malloc((size_t)n * sizeof(float));
    uint8_t *used = (uint8_t *)glorp_calloc((size_t)n, sizeof(uint8_t));

    for (int32_t i = 0; i < n; i++) {
        order[i] = i;
        scores[i] = boxes[i].score;
    }

    int32_t kept = 0;
    float inv_sigma = 1.0f / sigma;

    for (int32_t step = 0; step < n; step++) {
        int32_t best_pos = -1;
        float best_s = -1.0f;
        for (int32_t i = 0; i < n; i++) {
            int32_t idx = order[i];
            if (!used[idx] && scores[idx] > best_s) {
                best_s = scores[idx];
                best_pos = idx;
            }
        }
        if (best_pos < 0 || best_s < score_thresh) {
            break;
        }
        used[best_pos] = 1;
        out->kept_indices[kept] = best_pos;
        out->kept_scores[kept] = best_s;
        kept++;

        const ObbBox *ref = &boxes[best_pos];
        for (int32_t i = 0; i < n; i++) {
            if (used[i] || boxes[i].class_id != ref->class_id) continue;
            float iou = obb_polygon_iou(ref, &boxes[i]);
            if (iou > 0.0f) {
                scores[i] *= expf(-(iou * iou) * inv_sigma);
            }
        }
    }
    out->count = kept;
}

void evaluate_pr(
    const ObbBox *gt_boxes,
    int32_t num_gt,
    const ObbBox *cand_boxes,
    const NmsOutput *det,
    float match_iou,
    float *out_precision,
    float *out_recall
) {
    uint8_t *gt_matched = (uint8_t *)glorp_calloc((size_t)num_gt, sizeof(uint8_t));
    int32_t tp = 0;

    for (int32_t i = 0; i < det->count; i++) {
        const ObbBox *b = &cand_boxes[det->kept_indices[i]];
        int32_t best_g = -1;
        float best_iou = match_iou;
        for (int32_t g = 0; g < num_gt; g++) {
            if (gt_matched[g] || gt_boxes[g].class_id != b->class_id) continue;
            float iou = obb_polygon_iou(b, &gt_boxes[g]);
            if (iou >= best_iou) {
                best_iou = iou;
                best_g = g;
            }
        }
        if (best_g >= 0) {
            gt_matched[best_g] = 1;
            tp++;
        }
    }

    *out_precision = det->count > 0 ? (float)tp / (float)det->count : 0.0f;
    *out_recall = num_gt > 0 ? (float)tp / (float)num_gt : 0.0f;
}
