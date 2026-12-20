#pragma once

#include <stdint.h>
#include "grid.hpp"

struct SmoothedPath {
    int32_t  len;
    Point2D *points;
    uint32_t los_checks;
};

// Supercover Bresenham line-of-sight check respecting agent clearance and uniform-or-lower terrain cost.
bool bresenham_los_clear(
    const TerrainGrid &grid,
    Point2D a,
    Point2D b,
    uint8_t min_clearance,
    uint8_t max_terrain_cost
);

// String-pull raw A* path via greedy furthest-reachable Bresenham line-of-sight smoothing.
SmoothedPath smooth_path_bresenham(
    const TerrainGrid &grid,
    const Point2D *raw_pts,
    int32_t raw_len,
    uint8_t min_clearance,
    Point2D *out_buf
);
