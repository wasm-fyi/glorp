#ifndef SIMD_ADC_H
#define SIMD_ADC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

float pq_simd_l2_sq(const float *a, const float *b, int dim);
void pq_simd_sub_vec(const float *a, const float *b, float *out, int dim);
void pq_simd_build_lut(const float *residual, const float *subCentroids, float *lut, int M, int K_sub, int d_sub);
void pq_simd_adc_scan(const uint8_t *codes, int count, const float *lut, int K_sub, float *outDists);

#ifdef __cplusplus
}
#endif

#endif
