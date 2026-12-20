#pragma once

#include <stdint.h>
#include <stddef.h>
#include <string.h>

namespace sat {

static inline int32_t clamp_i32(int32_t v, int32_t lo, int32_t hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

// Builds a 1-padded (w+1) x (h+1) x 4-channel 64-bit Summed-Area Table
static inline void build_sat_rgba(
    const uint8_t* src,
    int32_t w,
    int32_t h,
    uint64_t* sat
) {
    const int32_t stride = (w + 1) * 4;
    memset(sat, 0, static_cast<size_t>(stride) * sizeof(uint64_t));

    for (int32_t y = 0; y < h; ++y) {
        const uint8_t* srow = src + static_cast<size_t>(y * w) * 4;
        const uint64_t* prev_row = sat + static_cast<size_t>(y) * stride;
        uint64_t* cur_row = sat + static_cast<size_t>(y + 1) * stride;

        uint64_t row_acc[4] = {0, 0, 0, 0};
        cur_row[0] = 0;
        cur_row[1] = 0;
        cur_row[2] = 0;
        cur_row[3] = 0;

        for (int32_t x = 0; x < w; ++x) {
            const int32_t sx = x * 4;
            const int32_t dx = (x + 1) * 4;
            for (int c = 0; c < 4; ++c) {
                row_acc[c] += srow[sx + c];
                cur_row[dx + c] = row_acc[c] + prev_row[dx + c];
            }
        }
    }
}

static inline void query_box(
    const uint64_t* sat,
    int32_t w,
    int32_t h,
    int32_t cx,
    int32_t cy,
    int32_t rx,
    int32_t ry,
    uint8_t* out_px
) {
    const int32_t x0 = clamp_i32(cx - rx, 0, w - 1);
    const int32_t y0 = clamp_i32(cy - ry, 0, h - 1);
    const int32_t x1 = clamp_i32(cx + rx, 0, w - 1);
    const int32_t y1 = clamp_i32(cy + ry, 0, h - 1);

    const int32_t stride = (w + 1) * 4;
    const uint64_t* tl = sat + static_cast<size_t>(y0) * stride + x0 * 4;
    const uint64_t* tr = sat + static_cast<size_t>(y0) * stride + (x1 + 1) * 4;
    const uint64_t* bl = sat + static_cast<size_t>(y1 + 1) * stride + x0 * 4;
    const uint64_t* br = sat + static_cast<size_t>(y1 + 1) * stride + (x1 + 1) * 4;

    const uint64_t area = static_cast<uint64_t>(x1 - x0 + 1) * static_cast<uint64_t>(y1 - y0 + 1);
    const uint64_t half = area >> 1;

    for (int c = 0; c < 4; ++c) {
        uint64_t sum = br[c] + tl[c] - tr[c] - bl[c];
        out_px[c] = static_cast<uint8_t>((sum + half) / area);
    }
}

static inline void box_blur_pass(
    const uint8_t* src,
    uint8_t* dst,
    uint64_t* sat,
    int32_t w,
    int32_t h,
    int32_t radius
) {
    build_sat_rgba(src, w, h, sat);
    for (int32_t y = 0; y < h; ++y) {
        uint8_t* drow = dst + static_cast<size_t>(y * w) * 4;
        for (int32_t x = 0; x < w; ++x) {
            query_box(sat, w, h, x, y, radius, radius, drow + x * 4);
        }
    }
}

// Spatially-varying O(1)/pixel blur simulating radial depth-of-field tilt-shift
static inline void variable_radius_blur(
    const uint8_t* src,
    uint8_t* dst,
    uint64_t* sat,
    int32_t w,
    int32_t h
) {
    build_sat_rgba(src, w, h, sat);
    const int32_t cx = w / 2;
    const int32_t cy = h / 2;
    const int32_t max_r2 = cx * cx + cy * cy;

    for (int32_t y = 0; y < h; ++y) {
        uint8_t* drow = dst + static_cast<size_t>(y * w) * 4;
        int32_t dy = y - cy;
        for (int32_t x = 0; x < w; ++x) {
            int32_t dx = x - cx;
            int32_t r2 = dx * dx + dy * dy;
            int32_t rx = (r2 * 8) / max_r2;
            int32_t ry = ((dx * dx * 3 + dy * dy * 9) / max_r2);
            query_box(sat, w, h, x, y, rx, ry, drow + x * 4);
        }
    }
}

} // namespace sat
