#ifndef HOUGH_H
#define HOUGH_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define IMG_W 96
#define IMG_H 96
#define THETA_BINS 180

typedef struct {
    int16_t gx;
    int16_t gy;
    uint16_t mag;
} EdgeGrad;

typedef struct {
    int w;
    int h;
    int edge_count;
    EdgeGrad *grads;
    uint8_t *is_edge;
} EdgeMap;

typedef struct {
    int16_t cos_q14[THETA_BINS];
    int16_t sin_q14[THETA_BINS];
} HoughTrigLUT;

typedef struct {
    int16_t rho;
    int16_t theta_deg;
    uint32_t votes;
} LinePeak;

typedef struct {
    int16_t cx;
    int16_t cy;
    int16_t r;
    uint32_t votes;
} CirclePeak;

void compute_sobel_edges(const uint8_t *img, int w, int h, EdgeMap *out, uint16_t edge_thresh);
void build_trig_lut(HoughTrigLUT *lut);

int hough_lines(
    const EdgeMap *edges,
    const HoughTrigLUT *lut,
    uint16_t min_votes,
    LinePeak *peaks,
    int max_peaks,
    uint64_t *accum_energy
);

int hough_circles_gradient(
    const EdgeMap *edges,
    int r_min,
    int r_max,
    uint16_t min_votes,
    CirclePeak *peaks,
    int max_peaks,
    uint64_t *accum_energy
);

void gen_line_kat_scene(uint8_t *img, int w, int h);
void gen_circle_kat_scene(uint8_t *img, int w, int h);
void gen_mixed_scene(uint8_t *img, int w, int h, uint32_t round);

#endif
