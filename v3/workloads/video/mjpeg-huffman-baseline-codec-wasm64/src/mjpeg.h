#ifndef GLORP_MJPEG_H
#define GLORP_MJPEG_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    MJPEG_420 = 0,
    MJPEG_422 = 1
} MjpegSubsampling;

typedef struct {
    uint16_t width;
    uint16_t height;
    MjpegSubsampling subsampling;
    uint8_t quality;
} MjpegEncodeParams;

size_t mjpeg_encode_rgb24(const uint8_t* rgb, const MjpegEncodeParams* params,
                          uint8_t* out_jpeg, size_t out_cap);

int mjpeg_decode_rgb24(const uint8_t* jpeg, size_t jpeg_len,
                       uint8_t* out_rgb, size_t out_cap,
                       uint16_t* out_width, uint16_t* out_height,
                       MjpegSubsampling* out_subsampling);

#endif
