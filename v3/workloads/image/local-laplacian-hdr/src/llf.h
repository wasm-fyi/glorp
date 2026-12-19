#ifndef LLF_H
#define LLF_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define LLF_MAX_LEVELS 7
#define LLF_SAMPLES 14

typedef struct {
    int width;
    int height;
    float *data;
} FloatImage;

typedef struct {
    int levels;
    FloatImage lvl[LLF_MAX_LEVELS];
} Pyramid;

typedef struct {
    float alpha;   /* < 1.0 boosts local micro-contrast; > 1.0 smooths */
    float beta;    /* < 1.0 compresses HDR large-scale edges */
    float sigma_r; /* edge amplitude threshold in normalized log-luma */
    int num_samples;
} LlfParams;

typedef struct {
    float input_dr;
    float output_dr;
    float mean_local_contrast_in;
    float mean_local_contrast_out;
    float halo_overshoot;
} LlfStats;

FloatImage llf_alloc_image(int w, int h);
void llf_build_gaussian(const FloatImage *src, Pyramid *pyr, int levels);
void llf_build_laplacian(const FloatImage *src, Pyramid *pyr, int levels);
void llf_collapse_laplacian(const Pyramid *lap, FloatImage *out);

void llf_downsample_2x(const FloatImage *src, FloatImage *dst, float *tmp);
void llf_upsample_2x(const FloatImage *src, FloatImage *dst, float *tmp);

void llf_apply_fast(const FloatImage *log_luma, FloatImage *out_luma,
                    const LlfParams *params, LlfStats *stats);

#endif /* LLF_H */
