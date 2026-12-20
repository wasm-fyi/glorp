#pragma once

#include <stddef.h>
#include <stdint.h>

namespace video {

enum class ColorMatrix : uint8_t {
    BT601_Studio = 0, // Y in [16, 235], Cb/Cr in [16, 240]
    BT709_Studio = 1, // Y in [16, 235], Cb/Cr in [16, 240]
    BT601_Full   = 2, // JPEG-style full-range [0, 255]
};

struct Rgb24View {
    const uint8_t* data;
    int width;
    int height;
    int stride; // bytes per scanline (>= width * 3)
};

struct Yuv420Planar {
    uint8_t* y;
    uint8_t* u;
    uint8_t* v;
    int width;
    int height;
    int yStride;
    int cStride; // >= (width + 1) / 2
};

// Converts packed RGB24 scanlines to planar YUV420 (I420) using exact 2x2 box chroma subsampling.
// Handles arbitrary positive dimensions (including odd widths/heights via border replication).
bool convertRgb24ToYuv420(const Rgb24View& src, Yuv420Planar& dst, ColorMatrix matrix);

// Reconstructs RGB24 from planar YUV420 (nearest/box chroma upsampling) for distortion checks.
bool reconstructYuv420ToRgb24(const Yuv420Planar& src, uint8_t* dstRgb, int dstStride, ColorMatrix matrix);

// Computes per-channel Sum of Absolute Differences between two packed RGB24 buffers.
uint64_t computeRgbSad(const Rgb24View& a, const Rgb24View& b);

} // namespace video
