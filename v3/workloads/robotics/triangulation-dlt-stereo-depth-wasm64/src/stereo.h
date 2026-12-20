#ifndef GLORP_STEREO_H
#define GLORP_STEREO_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define STEREO_W 160
#define STEREO_H 120
#define STEREO_PIX (STEREO_W * STEREO_H)
#define MAX_DISP 32

typedef struct {
    double fx;
    double fy;
    double cx;
    double cy;
    double baseline;
    double P_L[12]; // 3x4 left projection matrix
    double P_R[12]; // 3x4 right projection matrix
} StereoCamera;

typedef struct {
    uint8_t *left;     // [STEREO_PIX]
    uint8_t *right;    // [STEREO_PIX]
    float   *gt_disp;  // [STEREO_PIX]
} StereoFrame;

typedef struct {
    uint32_t *census_l;   // [STEREO_PIX]
    uint32_t *census_r;   // [STEREO_PIX]
    uint8_t  *cost_vol;   // [STEREO_PIX * MAX_DISP]
    uint16_t *agg_cost;   // [STEREO_PIX * MAX_DISP]
    int16_t  *line_prev;  // [STEREO_W * MAX_DISP]
    int16_t  *line_cur;   // [STEREO_W * MAX_DISP]
    float    *disp_l;     // [STEREO_PIX]
    float    *disp_r;     // [STEREO_PIX]
    float    *disp_filt;  // [STEREO_PIX]
} SgmWorkspace;

typedef struct {
    double x;
    double y;
    double z;
} Point3D;

void init_stereo_camera(StereoCamera *cam, double fx, double fy, double cx, double cy, double baseline);
void synthesize_stereo_scene(const StereoCamera *cam, StereoFrame *frame, int scene_id);

void compute_census_and_cost(const StereoFrame *frame, SgmWorkspace *ws);
void sgm_aggregate_8path_simd(const StereoFrame *frame, SgmWorkspace *ws, int p1, int p2_base);

void wta_subpixel_and_lr_check(SgmWorkspace *ws);
void median_filter_3x3(const float *src, float *dst);
bool triangulate_dlt_4x4(const StereoCamera *cam, double uL, double vL, double uR, double vR, Point3D *out_pt);

#endif /* GLORP_STEREO_H */
