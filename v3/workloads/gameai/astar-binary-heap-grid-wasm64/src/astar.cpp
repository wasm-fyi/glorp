#include "astar.hpp"

static inline int32_t iabs32(int32_t v) {
    return v < 0 ? -v : v;
}

static inline uint32_t octile_heuristic(
    int32_t x, int32_t y,
    int32_t gx, int32_t gy,
    int32_t sx, int32_t sy,
    uint32_t *out_tie
) {
    int32_t dx = iabs32(x - gx);
    int32_t dy = iabs32(y - gy);
    int32_t dmin = dx < dy ? dx : dy;
    int32_t dmax = dx > dy ? dx : dy;
    // Nominal min terrain cost = 10; cardinal = 10 * 10 = 100, diagonal = 10 * 14 = 140
    // Using D=100, D2=141: admissible since min terrain weight >= 10 and 141*10 = 1410 <= sqrt(2)*1000
    uint32_t h = (uint32_t)(1000 * (dmax - dmin) + 1410 * dmin);

    // Cross-product straight-line tie-breaker (does not alter primary f-score)
    int32_t dx1 = x - gx;
    int32_t dy1 = y - gy;
    int32_t dx2 = sx - gx;
    int32_t dy2 = sy - gy;
    int32_t cross = iabs32(dx1 * dy2 - dx2 * dy1);
    *out_tie = h + (uint32_t)(cross > 65535 ? 65535 : cross);
    return h;
}

void AStarPlanner::init(int32_t max_w, int32_t max_h) {
    max_cells_ = max_w * max_h;
    open_heap_.init(max_cells_);
    int32_t words = (max_cells_ + 31) >> 5;
    closed_bits_ = (uint32_t *)glorp_calloc((size_t)words, sizeof(uint32_t));
    g_cost_ = (uint32_t *)glorp_malloc((size_t)max_cells_ * sizeof(uint32_t));
    parent_ = (int32_t *)glorp_malloc((size_t)max_cells_ * sizeof(int32_t));
    touched_ = (int32_t *)glorp_malloc((size_t)max_cells_ * sizeof(int32_t));
    path_buf_ = (Point2D *)glorp_malloc((size_t)max_cells_ * sizeof(Point2D));
    for (int32_t i = 0; i < max_cells_; i++) {
        g_cost_[i] = 0xFFFFFFFFU;
        parent_[i] = -1;
    }
}

PathResult AStarPlanner::find_path(
    const TerrainGrid &grid,
    Point2D start,
    Point2D goal,
    uint8_t min_clearance
) {
    PathResult res{false, 0, 0, 0, path_buf_};
    if (!grid.passable(start.x, start.y, min_clearance) ||
        !grid.passable(goal.x, goal.y, min_clearance)) {
        return res;
    }

    int32_t touched_count = 0;
    int32_t start_id = grid.idx(start.x, start.y);
    int32_t goal_id = grid.idx(goal.x, goal.y);

    auto touch = [&](int32_t cell) {
        if (g_cost_[cell] == 0xFFFFFFFFU) {
            touched_[touched_count++] = cell;
        }
    };

    touch(start_id);
    g_cost_[start_id] = 0;
    parent_[start_id] = start_id;
    uint32_t tie0 = 0;
    uint32_t h0 = octile_heuristic(start.x, start.y, goal.x, goal.y, start.x, start.y, &tie0);
    open_heap_.push_or_decrease(start_id, ((uint64_t)h0 << 32) | tie0);

    static constexpr int32_t DX[8] = {1, -1, 0, 0, 1, 1, -1, -1};
    static constexpr int32_t DY[8] = {0, 0, 1, -1, 1, -1, 1, -1};

    while (!open_heap_.empty()) {
        int32_t cur = open_heap_.pop_min();
        set_closed(cur);
        res.expanded_nodes++;

        if (cur == goal_id) {
            res.found = true;
            res.raw_cost = g_cost_[cur];
            // Reconstruct in reverse then reverse in-place
            int32_t len = 0;
            int32_t p = goal_id;
            while (true) {
                path_buf_[len++] = Point2D{p % grid.width, p / grid.width};
                if (p == start_id) break;
                p = parent_[p];
            }
            for (int32_t i = 0; i < len / 2; i++) {
                Point2D tmp = path_buf_[i];
                path_buf_[i] = path_buf_[len - 1 - i];
                path_buf_[len - 1 - i] = tmp;
            }
            res.raw_len = len;
            break;
        }

        int32_t cx = cur % grid.width;
        int32_t cy = cur / grid.width;
        uint32_t cur_g = g_cost_[cur];
        uint32_t cur_w = (uint32_t)grid.get_cost(cx, cy);

        for (int dir = 0; dir < 8; dir++) {
            int32_t nx = cx + DX[dir];
            int32_t ny = cy + DY[dir];
            if (!grid.passable(nx, ny, min_clearance)) continue;

            // Corner-cutting prevention on diagonal moves
            if (dir >= 4) {
                if (!grid.passable(cx + DX[dir], cy, min_clearance) ||
                    !grid.passable(cx, cy + DY[dir], min_clearance)) {
                    continue;
                }
            }

            int32_t nid = grid.idx(nx, ny);
            if (is_closed(nid)) continue;

            uint32_t next_w = (uint32_t)grid.get_cost(nx, ny);
            uint32_t avg_w = (cur_w + next_w); // 2 * average terrain cost
            uint32_t step_cost = (dir < 4) ? (50U * avg_w) : (71U * avg_w);
            uint32_t cand_g = cur_g + step_cost;

            if (cand_g < g_cost_[nid]) {
                touch(nid);
                g_cost_[nid] = cand_g;
                parent_[nid] = cur;
                uint32_t tie = 0;
                uint32_t h = octile_heuristic(nx, ny, goal.x, goal.y, start.x, start.y, &tie);
                uint32_t f = cand_g + h;
                open_heap_.push_or_decrease(nid, ((uint64_t)f << 32) | tie);
            }
        }
    }

    // Reset only touched cells so repeated queries stay O(expanded)
    open_heap_.reset_touched(touched_, touched_count);
    for (int32_t i = 0; i < touched_count; i++) {
        int32_t c = touched_[i];
        closed_bits_[c >> 5] &= ~(1U << (c & 31));
        g_cost_[c] = 0xFFFFFFFFU;
        parent_[c] = -1;
    }

    return res;
}
