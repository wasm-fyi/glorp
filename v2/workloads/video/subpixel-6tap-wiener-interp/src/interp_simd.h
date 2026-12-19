#ifndef INTERP_SIMD_H
#define INTERP_SIMD_H

#include <stdint.h>

#define FRAME_W 128
#define FRAME_H 96
#define BLK_W   16
#define BLK_H   16

/* Synthesizes a 128x96 reference luma frame with padded border margin. */
void synthesize_luma_plane(uint8_t *plane, int stride, int w, int h, float shift_x, float shift_y);

/* HEVC 8-tap separable quarter-pel interpolation of a 16x16 block using 16-bit intermediate strip. */
void hevc_interp_8tap_qpel_16x16(
    const uint8_t *ref_top_left,
    int ref_stride,
    int frac_x,
    int frac_y,
    uint8_t *dst_16x16,
    int16_t *strip_16x23
);

/* H.264 6-tap Wiener half-pel + bilinear quarter-pel interpolation of a 16x16 block. */
void h264_interp_6tap_qpel_16x16(
    const uint8_t *ref_top_left,
    int ref_stride,
    int frac_x,
    int frac_y,
    uint8_t *dst_16x16,
    int16_t *strip_16x21
);

/* SIMD128 16x16 SAD between target block and predicted 16x16 block. */
uint32_t sad_16x16_simd(const uint8_t *cur, int cur_stride, const uint8_t *pred_16x16);

#endif
