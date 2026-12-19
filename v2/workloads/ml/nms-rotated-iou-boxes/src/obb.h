#ifndef OBB_H
#define OBB_H

#include <stdint.h>
#include <stdbool.h>

#define NUM_CLASSES 12
#define NUM_GT      48
#define NUM_BOXES   640

typedef struct {
    float cx;
    float cy;
    float w;
    float h;
    float angle;   /* radians in [-pi/2, pi/2] */
    float score;
    int32_t class_id;
    float area;
    float vx[4];   /* CCW corners x */
    float vy[4];   /* CCW corners y */
    float xmin;
    float xmax;
    float ymin;
    float ymax;
} ObbBox;

typedef struct {
    int32_t *kept_indices;
    float *kept_scores;
    int32_t count;
} NmsOutput;

void obb_prepare(ObbBox *box);
bool obb_aabb_overlap_simd(const ObbBox *a, const ObbBox *b);
float obb_polygon_iou(const ObbBox *a, const ObbBox *b);
float obb_aabb_iou(const ObbBox *a, const ObbBox *b);

void generate_detection_scene(
    uint64_t seed,
    ObbBox *gt_boxes,
    int32_t num_gt,
    ObbBox *cand_boxes,
    int32_t num_cands
);

void run_hard_nms(
    const ObbBox *boxes,
    int32_t n,
    float iou_thresh,
    bool class_aware,
    NmsOutput *out
);

void run_soft_nms_gaussian(
    const ObbBox *boxes,
    int32_t n,
    float sigma,
    float score_thresh,
    NmsOutput *out
);

void evaluate_pr(
    const ObbBox *gt_boxes,
    int32_t num_gt,
    const ObbBox *cand_boxes,
    const NmsOutput *det,
    float match_iou,
    float *out_precision,
    float *out_recall
);

#endif
