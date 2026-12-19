#pragma once

#include <stdint.h>
#include "grid.hpp"
#include "heap4.hpp"

struct PathResult {
    bool     found;
    uint32_t raw_cost;
    uint32_t expanded_nodes;
    int32_t  raw_len;
    Point2D *raw_points;
};

class AStarPlanner {
public:
    void init(int32_t max_w, int32_t max_h);
    PathResult find_path(const TerrainGrid &grid, Point2D start, Point2D goal, uint8_t min_clearance);

private:
    int32_t   max_cells_ = 0;
    Heap4     open_heap_;
    uint32_t *closed_bits_ = nullptr;
    uint32_t *g_cost_ = nullptr;
    int32_t  *parent_ = nullptr;
    int32_t  *touched_ = nullptr;
    Point2D  *path_buf_ = nullptr;

    inline bool is_closed(int32_t cell) const {
        return (closed_bits_[cell >> 5] >> (cell & 31)) & 1U;
    }

    inline void set_closed(int32_t cell) {
        closed_bits_[cell >> 5] |= (1U << (cell & 31));
    }
};
