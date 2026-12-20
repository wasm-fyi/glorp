#ifndef PNG_FILTER_H
#define PNG_FILTER_H

#include <stdint.h>
#include <stddef.h>

enum {
    PNG_FILTER_NONE = 0,
    PNG_FILTER_SUB = 1,
    PNG_FILTER_UP = 2,
    PNG_FILTER_AVG = 3,
    PNG_FILTER_PAETH = 4
};

/*
 * Encodes an RGBA8 image (width * height * 4 bytes) into PNG filtered scanlines
 * (height * (1 + width * 4) bytes), selecting the optimal per-row filter via
 * simd128 Sum-of-Absolute-Differences (SAD). Populates filter_counts[5].
 */
void png_filter_encode_rgba_simd(
    const uint8_t *rgba,
    uint32_t width,
    uint32_t height,
    uint8_t *filtered_out,
    uint32_t filter_counts[5]
);

/*
 * Reconstructs an RGBA8 image in-place or into dst_rgba from PNG filtered
 * scanlines (height * (1 + width * 4) bytes) using simd128 vector paths for
 * Up/Avg/Sub/None and exact Paeth predictor. Returns 0 on success, -1 on invalid filter.
 */
int png_filter_decode_rgba_simd(
    const uint8_t *filtered_in,
    uint32_t width,
    uint32_t height,
    uint8_t *rgba_out
);

#endif
