#include "smoothing.hpp"

static inline int32_t s_abs(int32_t v) { return v < 0 ? -v : v; }

bool bresenham_los_clear(
    const TerrainGrid &grid,
    Point2D a,
    Point2D b,
    uint8_t min_clearance,
    uint8_t max_terrain_cost
) {
    int32_t x = a.x;
    int32_t y = a.y;
    int32_t dx = s_abs(b.x - a.x);
    int32_t dy = s_abs(b.y - a.y);
    int32_t sx = (a.x < b.x) ? 1 : -1;
    int32_t sy = (a.y < b.y) ? 1 : -1;

    if (!grid.passable(x, y, min_clearance) || grid.get_cost(x, y) > max_terrain_cost) {
        return false;
    }

    int32_t err = dx - dy;
    int32_t steps = dx + dy;

    for (int32_t s = 0; s < steps && (x != b.x || y != b.y); s++) {
        int32_t e2 = 2 * err;
        int32_t nx = x;
        int32_t ny = y;
        bool step_x = (e2 > -dy);
        bool step_y = (e2 < dx);

        if (step_x && step_y) {
            // Supercover: check both orthogonal corner cells to prevent grazing wall corners
            if (!grid.passable(x + sx, y, min_clearance) || grid.get_cost(x + sx, y) > max_terrain_cost) {
                return false;
            }
            if (!grid.passable(x, y + sy, min_clearance) || grid.get_cost(x, y + sy) > max_terrain_cost) {
                return false;
            }
            err -= dy;
            err += dx;
            nx += sx;
            ny += sy;
        } else if (step_x) {
            err -= dy;
            nx += sx;
        } else if (step_y) {
            err += dx;
            ny += sy;
        }

        x = nx;
        y = ny;
        if (!grid.passable(x, y, min_clearance) || grid.get_cost(x, y) > max_terrain_cost) {
            return false;
        }
    }
    return true;
}

SmoothedPath smooth_path_bresenham(
    const TerrainGrid &grid,
    const Point2D *raw_pts,
    int32_t raw_len,
    uint8_t min_clearance,
    Point2D *out_buf
) {
    SmoothedPath sp{0, out_buf, 0};
    if (raw_len <= 0) return sp;

    out_buf[sp.len++] = raw_pts[0];
    if (raw_len == 1) return sp;

    int32_t anchor = 0;
    while (anchor < raw_len - 1) {
        // Track highest terrain cost along sub-segment so smoothing never cuts through slower mud/ford
        uint8_t seg_max_cost = grid.get_cost(raw_pts[anchor].x, raw_pts[anchor].y);
        int32_t furthest = anchor + 1;

        for (int32_t cand = anchor + 2; cand < raw_len; cand++) {
            uint8_t c = grid.get_cost(raw_pts[cand].x, raw_pts[cand].y);
            if (c > seg_max_cost) seg_max_cost = c;
            sp.los_checks++;
            if (bresenham_los_clear(grid, raw_pts[anchor], raw_pts[cand], min_clearance, seg_max_cost)) {
                furthest = cand;
            }
        }
        out_buf[sp.len++] = raw_pts[furthest];
        anchor = furthest;
    }
    return sp;
}
