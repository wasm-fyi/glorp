#ifndef SIMD_ICA_H
#define SIMD_ICA_H

#ifdef __cplusplus
extern "C" {
#endif

void ica_simd_center_and_cov(float *X, float *cov, int C, int N);
void ica_simd_matmul_cn(const float *M, const float *X, float *Y, int C, int N);
void ica_simd_logcosh_step(const float *W, const float *Z, float *W_new, float *U_buf, int C, int N, float alpha);
void ica_simd_kurtosis_step(const float *W, const float *Z, float *W_new, float *U_buf, int C, int N);

#ifdef __cplusplus
}
#endif

#endif
