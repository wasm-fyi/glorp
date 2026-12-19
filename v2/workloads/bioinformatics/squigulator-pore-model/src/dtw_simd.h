#ifndef DTW_SIMD_H
#define DTW_SIMD_H

#include <stdint.h>

void squig_zscore_simd(const float *raw, float *norm_out, int n, float *out_mean, float *out_std);
int squig_quantize_sat_i16(const float *src, int16_t *dst, int n, float scale);
float squig_dtw_band_simd(
    const float *query, int qlen,
    const float *ref_sig, int rlen,
    int band_radius,
    int16_t *path_q, int16_t *path_r,
    int *out_path_len
);

#endif
