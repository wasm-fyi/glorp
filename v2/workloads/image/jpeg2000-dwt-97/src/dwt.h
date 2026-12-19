#ifndef J2K_DWT_H
#define J2K_DWT_H

#include <stdint.h>
#include <stddef.h>

#define DWT_W 128
#define DWT_H 128
#define DWT_N (DWT_W * DWT_H)
#define DWT_LEVELS 4

void dwt53_forward_2d(int32_t *plane, int stride, int width, int height, int levels);
void dwt53_inverse_2d(int32_t *plane, int stride, int width, int height, int levels);

void dwt97_forward_2d(float *plane, int stride, int width, int height, int levels);
void dwt97_quantize_subbands(float *plane, int stride, int width, int height, int levels, int32_t *q_out);
void dwt97_inverse_2d(float *plane, int stride, int width, int height, int levels);

#endif /* J2K_DWT_H */
