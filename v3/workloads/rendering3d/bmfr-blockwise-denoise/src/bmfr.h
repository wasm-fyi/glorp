#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

#define BMFR_W 128
#define BMFR_H 96
#define BMFR_BLK 32
#define BMFR_BLK_PIX 1024
#define BMFR_FEATS 13
#define BMFR_COLS 16 /* 13 features + 3 RGB noisy radiance channels */

typedef struct {
    int width;
    int height;
    float *pos_x, *pos_y, *pos_z;
    float *nrm_x, *nrm_y, *nrm_z;
    float *albedo_r, *albedo_g, *albedo_b;
    float *noisy_r, *noisy_g, *noisy_b;     /* demodulated noisy irradiance */
    float *ref_r, *ref_g, *ref_b;         /* clean reference irradiance for MSE check */
    float *out_r, *out_g, *out_b;         /* denoised final remodulated RGB */
    float *accum_r, *accum_g, *accum_b;
    float *accum_w;
} BmfrFrame;

BmfrFrame *generate_cornell_gbuffer(int width, int height, uint64_t seed);
void bmfr_denoise_frame(BmfrFrame *f, int off_x, int off_y, float weight);
void bmfr_finalize_frame(BmfrFrame *f, float *noisy_mse_out, float *denoised_mse_out);

/* WAT helpers */
int32_t bmfr_extconst_salt(void);
int32_t bmfr_hint_col_active(float norm_sq, float eps);
int32_t bmfr_hint_r_diag_ok(float r_ii, float eps);
void bmfr_zero_col(void *col_ptr);
int32_t bmfr_block_pixels(void);
