#ifndef SIFT_H
#define SIFT_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define SIFT_OCTAVES      4
#define SIFT_INTERVALS    3
#define SIFT_GAUSS_LAYERS (SIFT_INTERVALS + 3) /* 6 Gaussian layers per octave */
#define SIFT_DOG_LAYERS   (SIFT_INTERVALS + 2) /* 5 DoG layers per octave */
#define SIFT_MAX_KP       1536
#define SIFT_DESC_DIM     128
#define SIFT_ORI_BINS     36

typedef struct {
    int width;
    int height;
    float *data;
} SiftImage;

typedef struct {
    int width;
    int height;
    SiftImage gauss[SIFT_GAUSS_LAYERS];
    SiftImage dog[SIFT_DOG_LAYERS];
    SiftImage grad_mag[SIFT_INTERVALS];
    SiftImage grad_ori[SIFT_INTERVALS];
} SiftOctave;

typedef struct {
    SiftOctave octaves[SIFT_OCTAVES];
    int num_octaves;
} SiftPyramid;

typedef struct {
    int octave;
    int layer;
    float x;         /* global image x */
    float y;         /* global image y */
    float oct_x;     /* octave-local sub-pixel x */
    float oct_y;     /* octave-local sub-pixel y */
    float oct_sigma; /* octave-local sigma */
    float sigma;     /* global scale */
    float angle;     /* dominant orientation in [-pi, pi] */
    float response;  /* |D(x_hat)| */
    uint8_t desc[SIFT_DESC_DIM];
} SiftKeypoint;

typedef struct {
    SiftKeypoint *kps;
    int count;
    int capacity;
    uint32_t raw_extrema;
    uint32_t rejected_contrast;
    uint32_t rejected_edge;
    uint32_t rejected_interp;
} SiftFeatureSet;

typedef struct {
    int query_idx;
    int train_idx;
    uint32_t dist1_sq;
    uint32_t dist2_sq;
} SiftMatch;

static inline float sift_clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline int sift_clampi(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

SiftImage sift_image_alloc(int w, int h);
void sift_gaussian_blur(const SiftImage *src, SiftImage *dst, float sigma);
void sift_build_pyramid(const SiftImage *base, SiftPyramid *pyr);

void sift_detect_extrema(const SiftPyramid *pyr, SiftFeatureSet *fs);
void sift_assign_orientations_and_descriptors(const SiftPyramid *pyr, SiftFeatureSet *fs);
int sift_match_descriptors(const SiftFeatureSet *query, const SiftFeatureSet *train,
                           SiftMatch *matches, int max_matches, float ratio_thresh);

#endif /* SIFT_H */
