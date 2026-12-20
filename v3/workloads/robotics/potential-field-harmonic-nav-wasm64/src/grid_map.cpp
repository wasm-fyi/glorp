#include "harmonic.hpp"
#include <string.h>

static void fill_rect(HarmonicGrid &g, int x0, int y0, int x1, int y1, CellKind k) {
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= GRID_W) x1 = GRID_W - 1;
    if (y1 >= GRID_H) y1 = GRID_H - 1;
    for (int y = y0; y <= y1; ++y) {
        for (int x = x0; x <= x1; ++x) {
            g.kind[y * GRID_W + x] = static_cast<uint8_t>(k);
        }
    }
}

void build_maze_world(HarmonicGrid &grid) {
    memset(grid.kind, CELL_FREE, sizeof(grid.kind));

    /* Outer arena boundary */
    fill_rect(grid, 0, 0, GRID_W - 1, 1, CELL_WALL);
    fill_rect(grid, 0, GRID_H - 2, GRID_W - 1, GRID_H - 1, CELL_WALL);
    fill_rect(grid, 0, 0, 1, GRID_H - 1, CELL_WALL);
    fill_rect(grid, GRID_W - 2, 0, GRID_W - 1, GRID_H - 1, CELL_WALL);

    /* Non-convex U-trap #1 (facing away from goal at (68, 66)) */
    fill_rect(grid, 14, 14, 34, 17, CELL_WALL);
    fill_rect(grid, 31, 14, 34, 36, CELL_WALL);
    fill_rect(grid, 14, 33, 34, 36, CELL_WALL);

    /* Non-convex U-trap #2 in upper-left quadrant */
    fill_rect(grid, 16, 48, 38, 51, CELL_WALL);
    fill_rect(grid, 35, 48, 38, 68, CELL_WALL);
    fill_rect(grid, 16, 65, 38, 68, CELL_WALL);

    /* Baffle walls creating serpentine corridor toward goal */
    fill_rect(grid, 45, 2, 48, 46, CELL_WALL);
    fill_rect(grid, 45, 58, 48, 77, CELL_WALL);
    fill_rect(grid, 56, 20, 59, 66, CELL_WALL);

    /* Central pillars */
    fill_rect(grid, 6, 40, 10, 44, CELL_WALL);
    fill_rect(grid, 64, 14, 70, 20, CELL_WALL);

    /* Goal region (2x2 Dirichlet sink at 0.0) */
    grid.goal_x = 69;
    grid.goal_y = 67;
    fill_rect(grid, grid.goal_x - 1, grid.goal_y - 1, grid.goal_x + 1, grid.goal_y + 1, CELL_GOAL);

    /* Initialize potential field: walls = 1.0, goal = 0.0, interior = 0.92 */
    for (int i = 0; i < GRID_N; ++i) {
        if (grid.kind[i] == CELL_WALL) {
            grid.phi[i] = 1.0f;
            grid.free_mask[i] = 0.0f;
        } else if (grid.kind[i] == CELL_GOAL) {
            grid.phi[i] = 0.0f;
            grid.free_mask[i] = 0.0f;
        } else {
            grid.phi[i] = 0.92f;
            grid.free_mask[i] = 1.0f;
        }
    }
}
