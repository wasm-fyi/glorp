#ifndef YUV_BT709_H
#define YUV_BT709_H

#include <stdint.h>

typedef enum {
    YUV_RANGE_LIMITED = 0,
    YUV_RANGE_FULL = 1
} YuvRange;

typedef enum {
    YUV_CHROMA_NEAREST = 0,
    YUV_CHROMA_BILINEAR = 1
} YuvChromaFilter;

typedef struct {
    const uint8_t *y;
    const uint8_t *u;
    const uint8_t *v;
    int width;
    int height;
    int y_stride;
    int uv_stride;
} Yuv420Frame;

void yuv420_to_rgba_bt709(
    const Yuv420Frame *frame,
    uint8_t *rgba_out,
    int rgba_stride,
    YuvRange range,
    YuvChromaFilter filter
);

void synth_yuv420_bars_and_ramps(
    uint8_t *y_buf,
    uint8_t *u_buf,
    uint8_t *v_buf,
    int width,
    int height,
    int y_stride,
    int uv_stride,
    int frame_idx,
    YuvRange range
);

#endif
