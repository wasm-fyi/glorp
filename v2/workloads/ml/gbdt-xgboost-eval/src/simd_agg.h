#ifndef SIMD_AGG_H
#define SIMD_AGG_H

#ifdef __cplusplus
extern "C" {
#endif

void xgb_simd_softmax4_batch(const float *margins, float *probs, int num_samples, float base_score);
void xgb_simd_logistic_batch(const float *margins4, float *probs, int num_samples, float base_score);

#ifdef __cplusplus
}
#endif

#endif
