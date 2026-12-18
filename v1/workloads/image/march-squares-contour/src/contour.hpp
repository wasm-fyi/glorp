#ifndef CONTOUR_HPP
#define CONTOUR_HPP

#include <stdint.h>
#include <stddef.h>

namespace ms {

struct Vec2 {
    float x;
    float y;
};

struct PolylineHeader {
    uint32_t offset;
    uint32_t count;
};

struct PolylineArena {
    Vec2 *points;
    uint32_t point_cap;
    uint32_t point_count;

    PolylineHeader *loops;
    uint32_t loop_cap;
    uint32_t loop_count;
};

struct ContourMetrics {
    uint32_t raw_loops;
    uint32_t raw_vertices;
    uint32_t simp_vertices;
    int64_t scaled_area_sum;
    uint64_t scaled_perim_sum;
};

// Allocates arena buffers from glorp_malloc; call glorp_heap_reset() before creating.
PolylineArena create_arena(uint32_t max_points, uint32_t max_loops);

// Extracts closed Marching Squares contours at `iso` from a WxH scalar alpha mask
// whose outer 1-pixel border is strictly below `iso`.
void extract_contours(const float *field, int w, int h, float iso, PolylineArena *arena);

// Simplifies every closed loop in `src` using iterative Douglas-Peucker with tolerance `eps`
// into `dst`, and computes geometric metrics (shoelace area, perimeter, vertex counts).
ContourMetrics simplify_all_loops(const PolylineArena *src, PolylineArena *dst, float eps);

} // namespace ms

#endif // CONTOUR_HPP
