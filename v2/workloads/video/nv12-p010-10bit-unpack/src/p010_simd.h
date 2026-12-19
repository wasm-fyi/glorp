#ifndef P010_SIMD_H
#define P010_SIMD_H

#include <stdint.h>

void p010_unpack_shift_and_upsample_row(
    const uint16_t *y_row,
    const uint16_t *uv_row0,
    const uint16_t *uv_row1,
    float *y_norm_out,
    float *cb_norm_out,
    float *cr_norm_out,
    int32_t width,
    int32_t y_is_odd
);

void bt2020_yuv_to_pq_rgb_f32_and_f16(
    const float *y_norm,
    const float *cb_norm,
    const float *cr_norm,
    float *rgb_f32_out,
    uint16_t *rgb_f16_out,
    int32_t count
);

void bulk_copy_u16(uint16_t *dst, const uint16_t *src, int32_t count);

#endif
