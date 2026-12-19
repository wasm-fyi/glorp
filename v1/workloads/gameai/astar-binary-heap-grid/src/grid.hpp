#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

struct Point2D {
    int32_t x;
    int32_t y;
};

struct TerrainGrid {
    int32_t width;
    int32_t height;
    uint8_t *cost;       // 0 = blocked wall, >0 = terrain traversal multiplier (10 = nominal)
    uint8_t *clearance;  // Chebyshev distance to nearest blocked cell or grid boundary

    void init(int32_t w, int32_t h) {
        width = w;
        height = h;
        size_t n = (size_t)w * (size_t)h;
        cost = (uint8_t *)glorp_malloc(n);
        clearance = (uint8_t *)glorp_malloc(n);
        for (size_t i = 0; i < n; i++) {
            cost[i] = 10;
            clearance[i] = 0;
        }
    }

    inline bool in_bounds(int32_t x, int32_t y) const {
        return x >= 0 && x < width && y >= 0 && y < height;
    }

    inline int32_t idx(int32_t x, int32_t y) const {
        return y * width + x;
    }

    inline uint8_t get_cost(int32_t x, int32_t y) const {
        return cost[idx(x, y)];
    }

    inline bool passable(int32_t x, int32_t y, uint8_t min_clearance) const {
        if (!in_bounds(x, y)) return false;
        int32_t id = idx(x, y);
        return cost[id] > 0 && clearance[id] >= min_clearance;
    }

    // Two-pass Chebyshev distance transform from walls & outer boundary
    void compute_clearance() {
        for (int32_t y = 0; y < height; y++) {
            for (int32_t x = 0; x < width; x++) {
                int32_t id = idx(x, y);
                if (cost[id] == 0) {
                    clearance[id] = 0;
                } else if (x == 0 || y == 0 || x == width - 1 || y == height - 1) {
                    clearance[id] = 1;
                } else {
                    uint8_t m = clearance[idx(x - 1, y)];
                    uint8_t u = clearance[idx(x, y - 1)];
                    uint8_t ul = clearance[idx(x - 1, y - 1)];
                    uint8_t ur = clearance[idx(x + 1, y - 1)];
                    if (u < m) m = u;
                    if (ul < m) m = ul;
                    if (ur < m) m = ur;
                    clearance[id] = (m < 254) ? (uint8_t)(m + 1) : 255;
                }
            }
        }
        for (int32_t y = height - 1; y >= 0; y--) {
            for (int32_t x = width - 1; x >= 0; x--) {
                int32_t id = idx(x, y);
                if (cost[id] == 0) continue;
                uint8_t m = clearance[id];
                if (x + 1 < width) {
                    uint8_t v = (uint8_t)(clearance[idx(x + 1, y)] + 1);
                    if (v < m) m = v;
                }
                if (y + 1 < height) {
                    uint8_t v = (uint8_t)(clearance[idx(x, y + 1)] + 1);
                    if (v < m) m = v;
                    if (x > 0) {
                        uint8_t dl = (uint8_t)(clearance[idx(x - 1, y + 1)] + 1);
                        if (dl < m) m = dl;
                    }
                    if (x + 1 < width) {
                        uint8_t dr = (uint8_t)(clearance[idx(x + 1, y + 1)] + 1);
                        if (dr < m) m = dr;
                    }
                }
                clearance[id] = m;
            }
        }
    }
};
