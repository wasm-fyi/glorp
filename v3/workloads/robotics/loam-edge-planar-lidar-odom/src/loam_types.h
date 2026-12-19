#ifndef LOAM_TYPES_H
#define LOAM_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <wasm_simd128.h>

#define LOAM_NUM_RINGS       16
#define LOAM_AZIMUTH_STEPS   180
#define LOAM_MAX_SCAN_PTS    (LOAM_NUM_RINGS * LOAM_AZIMUTH_STEPS)
#define LOAM_NUM_SECTORS     6
#define LOAM_NUM_FRAMES      14

#define LOAM_FEAT_NONE            0
#define LOAM_FEAT_CORNER_SHARP    2
#define LOAM_FEAT_CORNER_LESS     1
#define LOAM_FEAT_SURF_FLAT      -2
#define LOAM_FEAT_SURF_LESS      -1

typedef struct {
    float x;
    float y;
    float z;
    float range;
    float rel_time;     /* [0, 1] intra-sweep rolling-shutter timestamp */
    float curvature;
    uint16_t ring;
    uint16_t az_idx;
    int8_t label;
    uint8_t valid;
    uint16_t pad;
} LidarPoint;

typedef struct {
    double R[9];        /* Row-major 3x3 rotation matrix SO(3) */
    double t[3];        /* Translation vector in meters */
} SE3Pose;

typedef struct {
    LidarPoint *pts;    /* Allocated in memory64 heap */
    int32_t count;
    int32_t ring_start[LOAM_NUM_RINGS];
    int32_t ring_end[LOAM_NUM_RINGS];
} LidarScan;

typedef struct {
    LidarPoint *corner_sharp;
    int32_t num_corner_sharp;
    LidarPoint *corner_less;
    int32_t num_corner_less;
    LidarPoint *surf_flat;
    int32_t num_surf_flat;
    LidarPoint *surf_less;
    int32_t num_surf_less;
} LoamFeatures;

/* Small SE(3) & SO(3) inline math utilities */
void se3_identity(SE3Pose *p);
void se3_from_euler_xyz(SE3Pose *p, double rx, double ry, double rz, double tx, double ty, double tz);
void se3_from_twist(SE3Pose *p, const double xi[6]);
void se3_to_twist(const SE3Pose *p, double xi[6]);
void se3_compose(SE3Pose *out, const SE3Pose *a, const SE3Pose *b);
void se3_inverse(SE3Pose *out, const SE3Pose *a);
void se3_interp(SE3Pose *out, const SE3Pose *a, const SE3Pose *b, double alpha);
void se3_transform_point_f(const SE3Pose *p, float ix, float iy, float iz,
                           float *ox, float *oy, float *oz);
void se3_transform_point_d(const SE3Pose *p, double ix, double iy, double iz,
                           double *ox, double *oy, double *oz);

/* Relaxed-SIMD 3D squared distance helper */
static inline float loam_sqdist_relaxed(float ax, float ay, float az,
                                        float bx, float by, float bz) {
    v128_t va = wasm_f32x4_make(ax, ay, az, 0.0f);
    v128_t vb = wasm_f32x4_make(bx, by, bz, 0.0f);
    v128_t d = wasm_f32x4_sub(va, vb);
    v128_t sq = wasm_f32x4_relaxed_madd(d, d, wasm_f32x4_splat(0.0f));
    return wasm_f32x4_extract_lane(sq, 0)
         + wasm_f32x4_extract_lane(sq, 1)
         + wasm_f32x4_extract_lane(sq, 2);
}

#endif /* LOAM_TYPES_H */
