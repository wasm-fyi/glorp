#include "grid.hpp"
#include "astar.hpp"
#include "smoothing.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static void build_procedural_map(TerrainGrid &grid, int biome, uint64_t seed) {
    int32_t w = grid.width;
    int32_t h = grid.height;

    for (int32_t y = 0; y < h; y++) {
        for (int32_t x = 0; x < w; x++) {
            int32_t id = grid.idx(x, y);
            if (x == 0 || y == 0 || x == w - 1 || y == h - 1) {
                grid.cost[id] = 0;
                continue;
            }
            // Base grass = 10
            uint8_t c = 10;
            uint64_t r = glorp_splitmix64(&seed);

            if (biome == 0) {
                // Partitioned rooms & corridors with weighted rubble patches
                bool wall_x = ((x % 24) == 0) && ((y % 12) < 4 || (y % 12) > 7);
                bool wall_y = ((y % 24) == 0) && ((x % 16) < 5 || (x % 16) > 10);
                if (wall_x || wall_y) c = 0;
                else if ((r & 15ULL) == 0ULL) c = 22;
            } else if (biome == 1) {
                // River + shallow fords + swamp banks + wooden bridges
                int32_t river_cx = w / 2 + (y / 8) - (h / 16);
                int32_t dist = x - river_cx;
                if (dist < 0) dist = -dist;
                if (dist <= 2) {
                    bool bridge = (y >= 26 && y <= 29) || (y >= 94 && y <= 97);
                    c = bridge ? 10 : 42; // bridge vs deep ford
                } else if (dist <= 6) {
                    c = 25; // muddy bank
                } else if (((x * 7 + y * 13) % 37) == 0 && (r & 3ULL) == 0ULL) {
                    c = 0; // boulders
                }
            } else if (biome == 2) {
                // Urban city blocks with wide avenues & narrow alleys
                bool in_block = ((x % 18) >= 4 && (x % 18) <= 14) && ((y % 18) >= 4 && (y % 18) <= 14);
                if (in_block) {
                    c = 0;
                } else if ((x % 18) == 2 || (y % 18) == 2) {
                    c = 10; // paved road
                } else {
                    c = 14; // sidewalk
                }
            } else {
                // Forest maze with high-cost thickets and clearings
                if (((x & 7) == 0) && ((y & 3) != 1) && ((r & 3ULL) != 0ULL)) {
                    c = 0;
                } else if (((x + y) % 11) < 3) {
                    c = 20; // dense forest
                }
            }
            grid.cost[id] = c;
        }
    }

    // Ensure spawn/goal pads are open
    auto clear_pad = [&](int32_t px, int32_t py) {
        for (int32_t dy = -3; dy <= 3; dy++) {
            for (int32_t dx = -3; dx <= 3; dx++) {
                int32_t nx = px + dx;
                int32_t ny = py + dy;
                if (nx > 0 && ny > 0 && nx < w - 1 && ny < h - 1) {
                    grid.cost[grid.idx(nx, ny)] = 10;
                }
            }
        }
    };
    clear_pad(8, 8);
    clear_pad(w - 9, h - 9);
    clear_pad(8, h - 9);
    clear_pad(w - 9, 8);

    grid.compute_clearance();
}

static bool verify_invariants(AStarPlanner &planner) {
    TerrainGrid g;
    g.init(32, 32);
    for (int32_t y = 0; y < 32; y++) {
        for (int32_t x = 0; x < 32; x++) {
            g.cost[g.idx(x, y)] = (x == 0 || y == 0 || x == 31 || y == 31) ? 0 : 10;
        }
    }
    // Wall across x=16 with a 1-cell gap at y=16 (so clearance=1 passes, clearance=2 fails)
    for (int32_t y = 1; y < 31; y++) {
        if (y != 16) g.cost[g.idx(16, y)] = 0;
    }
    g.compute_clearance();

    Point2D *smooth_buf = (Point2D *)glorp_malloc(1024 * sizeof(Point2D));
    PathResult r1 = planner.find_path(g, {3, 3}, {27, 24}, 1);
    if (!r1.found) return false;
    SmoothedPath s1 = smooth_path_bresenham(g, r1.raw_points, r1.raw_len, 1, smooth_buf);
    if (s1.len < 2 || s1.points[0].x != 3 || s1.points[s1.len - 1].x != 27) return false;

    PathResult r2 = planner.find_path(g, {3, 3}, {27, 24}, 2);
    if (r2.found) return false; // 1-cell gap has clearance==1, must block clearance==2 agent

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    AStarPlanner planner;
    planner.init(128, 128);

    if (!verify_invariants(planner)) {
        return 0xDEAD000600000001ULL;
    }

    TerrainGrid grid;
    grid.init(128, 128);
    Point2D *smooth_buf = (Point2D *)glorp_malloc(16384 * sizeof(Point2D));

    const Point2D starts[3] = {{8, 8}, {8, 119}, {18, 64}};
    const Point2D goals[3]  = {{119, 119}, {119, 8}, {112, 58}};
    const uint8_t radii[3]  = {1, 2, 3};

    uint64_t telemetry[128];
    uint32_t t_idx = 0;

    for (int biome = 0; biome < 4; biome++) {
        build_procedural_map(grid, biome, 0xA57A40001ULL + (uint64_t)biome * 0x9E3779B97F4A7C15ULL);

        for (int q = 0; q < 3; q++) {
            Point2D s = starts[q];
            Point2D e = goals[q];
            uint8_t clr = radii[q];
            if (!grid.passable(s.x, s.y, clr)) s = {8, 8};
            if (!grid.passable(e.x, e.y, clr)) e = {119, 119};

            PathResult pr = planner.find_path(grid, s, e, clr);
            telemetry[t_idx++] = ((uint64_t)pr.found << 63) |
                                 ((uint64_t)pr.raw_cost << 32) |
                                 (uint64_t)pr.expanded_nodes;

            if (pr.found) {
                SmoothedPath sp = smooth_path_bresenham(grid, pr.raw_points, pr.raw_len, clr, smooth_buf);
                uint64_t wp_hash = glorp_fnv1a64_init();
                for (int32_t i = 0; i < sp.len; i++) {
                    wp_hash = glorp_fnv1a64_u64(wp_hash, ((uint64_t)sp.points[i].x << 16) | (uint64_t)sp.points[i].y);
                }
                telemetry[t_idx++] = ((uint64_t)pr.raw_len << 32) | (uint64_t)sp.len;
                telemetry[t_idx++] = wp_hash ^ ((uint64_t)sp.los_checks << 17);
            } else {
                telemetry[t_idx++] = 0;
                telemetry[t_idx++] = 0;
            }
        }
    }

    return (uint64_t)XXH64(telemetry, (size_t)t_idx * sizeof(uint64_t), 0xA57A2026ULL);
}
