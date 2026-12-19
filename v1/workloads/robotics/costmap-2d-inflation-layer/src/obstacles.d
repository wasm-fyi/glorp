module obstacles;

import costmap;

extern(C) @nogc nothrow:

void build_warehouse_map(ubyte* grid, uint frame) {
    for (uint i = 0; i < MAP_CELLS; i++) {
        grid[i] = FREE_SPACE;
    }

    // Perimeter walls
    for (uint x = 0; x < MAP_W; x++) {
        grid[x] = LETHAL_OBSTACLE;
        grid[(MAP_H - 1) * MAP_W + x] = LETHAL_OBSTACLE;
    }
    for (uint y = 0; y < MAP_H; y++) {
        grid[y * MAP_W] = LETHAL_OBSTACLE;
        grid[y * MAP_W + (MAP_W - 1)] = LETHAL_OBSTACLE;
    }

    // Warehouse racking aisles with doorway openings
    for (uint y = 20; y < 104; y++) {
        if (y < 48 || y > 62) {
            for (uint x = 28; x <= 32; x++) grid[y * MAP_W + x] = LETHAL_OBSTACLE;
            for (uint x = 62; x <= 66; x++) grid[y * MAP_W + x] = LETHAL_OBSTACLE;
            for (uint x = 94; x <= 98; x++) grid[y * MAP_W + x] = LETHAL_OBSTACLE;
        }
    }

    // Unobserved shadow pockets behind racks
    for (uint y = 24; y < 38; y++) {
        for (uint x = 33; x < 42; x++) {
            grid[y * MAP_W + x] = NO_INFORMATION;
        }
    }

    // Circular pillars
    int[3] px = [48, 80, 110];
    int[3] py = [84, 34, 72];
    for (uint p = 0; p < 3; p++) {
        for (int dy = -5; dy <= 5; dy++) {
            for (int dx = -5; dx <= 5; dx++) {
                if (dx * dx + dy * dy <= 22) {
                    int gx = px[p] + dx;
                    int gy = py[p] + dy;
                    if (gx >= 0 && gx < cast(int)MAP_W && gy >= 0 && gy < cast(int)MAP_H) {
                        grid[cast(uint)gy * MAP_W + cast(uint)gx] = LETHAL_OBSTACLE;
                    }
                }
            }
        }
    }

    // Moving dynamic obstacles (forklift / pedestrian footprints)
    int dyn_x = 16 + cast(int)((frame * 9) % 88);
    int dyn_y = 54 + cast(int)((frame * 5) % 14) - 7;
    for (int dy = -3; dy <= 3; dy++) {
        for (int dx = -3; dx <= 3; dx++) {
            if (dx * dx + dy * dy <= 10) {
                int gx = dyn_x + dx;
                int gy = dyn_y + dy;
                if (gx > 1 && gx < cast(int)MAP_W - 1 && gy > 1 && gy < cast(int)MAP_H - 1) {
                    grid[cast(uint)gy * MAP_W + cast(uint)gx] = LETHAL_OBSTACLE;
                }
            }
        }
    }
}
