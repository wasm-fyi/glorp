#ifndef GLORP_CONV2D_H
#define GLORP_CONV2D_H

#include <stdint.h>
#include <stddef.h>

#define IMG_H 24
#define IMG_W 24
#define C_IN  16
#define C_MID 16
#define C_OUT 16
#define KERNEL_SIZE 3

typedef struct {
    int8_t  input[IMG_H * IMG_W * C_IN];
    int8_t  w_conv1[C_MID * KERNEL_SIZE * KERNEL_SIZE * C_IN];
    int32_t b_conv1[C_MID];
    int32_t act1[IMG_H * IMG_W * C_MID];
    int8_t  act1_q8[IMG_H * IMG_W * C_MID];

    int16_t dw_in[IMG_H * IMG_W * C_MID];
    int16_t w_dw[KERNEL_SIZE * KERNEL_SIZE * C_MID];
    int16_t dw_out[IMG_H * IMG_W * C_MID];

    float   pw_in[IMG_H * IMG_W * C_MID];
    float   w_pw[C_OUT * C_MID];
    float   b_pw[C_OUT];
    float   res_scale[C_OUT];
    int32_t out_q[IMG_H * IMG_W * C_OUT];
} ConvWorkspace;

void conv_init_weights_and_input(ConvWorkspace *ws, uint32_t seed);
void conv2d_int8_3x3(ConvWorkspace *ws);
void depthwise_conv2d_q15(ConvWorkspace *ws);
void pointwise_fma_residual(ConvWorkspace *ws);
uint32_t conv_pool_and_checksum(const ConvWorkspace *ws);

#endif
