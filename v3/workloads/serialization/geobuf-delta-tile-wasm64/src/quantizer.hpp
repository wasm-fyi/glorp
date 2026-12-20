#pragma once
#include <stdint.h>
#include <stddef.h>

namespace mvt {

constexpr uint32_t CMD_MOVE_TO = 1;
constexpr uint32_t CMD_LINE_TO = 2;
constexpr uint32_t CMD_CLOSE_PATH = 7;
constexpr int32_t MVT_EXTENT = 4096;

struct Point2f {
    float x;
    float y;
};

struct Point2i {
    int32_t x;
    int32_t y;
};

inline uint32_t make_command(uint32_t cmd_id, uint32_t count) {
    return (cmd_id & 0x7u) | (count << 3);
}

inline uint32_t zigzag32(int32_t n) {
    return (static_cast<uint32_t>(n) << 1) ^ static_cast<uint32_t>(n >> 31);
}

inline int32_t unzigzag32(uint32_t n) {
    return static_cast<int32_t>((n >> 1) ^ (~(n & 1u) + 1u));
}

// Quantizes `count` [0.0, 1.0] tile-normalized float points to [0, MVT_EXTENT]
// integer grid coordinates using Wasm SIMD128 and saturating f2i truncation.
void quantize_points_simd(const Point2f* src, Point2i* dst, size_t count, int32_t extent);

// Computes signed shoelace area * 2 of a quantized ring.
int64_t ring_signed_area2(const Point2i* pts, size_t count);

// Ensures ring has the desired winding (cw_screen == true => area2 > 0).
void enforce_ring_winding(Point2i* pts, size_t count, bool cw_screen);

// Encodes Point / MultiPoint command stream into `out_cmds`, returns count.
size_t encode_point_commands(const Point2i* pts, size_t count, uint32_t* out_cmds, size_t cap);

// Encodes LineString command stream (skipping zero-delta points), returns count.
size_t encode_linestring_commands(const Point2i* pts, size_t count, uint32_t* out_cmds, size_t cap);

// Encodes Polygon rings (ring 0 exterior CW, rings 1..N-1 interior CCW) into `out_cmds`.
size_t encode_polygon_commands(
    const Point2i* const* rings,
    const size_t* ring_counts,
    size_t num_rings,
    uint32_t* out_cmds,
    size_t cap
);

} // namespace mvt
