module grid_map;

import los;
import mem;

fn void clear_map(los::GridMap* map, int w, int h) {
    map.width = w;
    map.height = h;
    mem::memset(&map.blocked[0], 0, (usz)(w * h));
    // Outer perimeter walls
    for (int x = 0; x < w; x++) {
        map.blocked[x] = 1;
        map.blocked[(h - 1) * w + x] = 1;
    }
    for (int y = 0; y < h; y++) {
        map.blocked[y * w] = 1;
        map.blocked[y * w + (w - 1)] = 1;
    }
}

fn void fill_rect(los::GridMap* map, int x0, int y0, int x1, int y1, char val) {
    if (x0 < 1) x0 = 1;
    if (y0 < 1) y0 = 1;
    if (x1 > map.width - 2) x1 = map.width - 2;
    if (y1 > map.height - 2) y1 = map.height - 2;
    for (int y = y0; y <= y1; y++) {
        int row = y * map.width;
        for (int x = x0; x <= x1; x++) {
            map.blocked[row + x] = val;
        }
    }
}

fn void fill_disk(los::GridMap* map, int cx, int cy, int r) {
    int r2 = r * r;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            if (dx * dx + dy * dy <= r2) {
                int x = cx + dx;
                int y = cy + dy;
                if (x > 0 && y > 0 && x < map.width - 1 && y < map.height - 1) {
                    map.blocked[y * map.width + x] = 1;
                }
            }
        }
    }
}

// Scenario 1: 96x96 Automated Warehouse with staggered storage racks & cross-aisles
fn void build_warehouse_map(los::GridMap* map) {
    clear_map(map, 96, 96);
    for (int col = 0; col < 5; col++) {
        int x0 = 12 + col * 16;
        fill_rect(map, x0, 10, x0 + 5, 36, 1);
        fill_rect(map, x0, 44, x0 + 5, 68, 1);
        fill_rect(map, x0, 74, x0 + 5, 88, 1);
    }
    // Pallets & parked AGV obstacles in cross-aisles
    fill_rect(map, 20, 39, 23, 41, 1);
    fill_rect(map, 52, 38, 55, 40, 1);
    fill_rect(map, 68, 70, 71, 72, 1);
    fill_disk(map, 38, 71, 2);
}

// Scenario 2: 96x96 Cluttered Indoor Office / Hospital with doorways and pillars
fn void build_office_map(los::GridMap* map) {
    clear_map(map, 96, 96);
    // Room dividers with staggered doorways
    fill_rect(map, 28, 1, 29, 32, 1);
    fill_rect(map, 28, 41, 29, 76, 1);
    fill_rect(map, 28, 84, 29, 94, 1);

    fill_rect(map, 58, 1, 59, 18, 1);
    fill_rect(map, 58, 27, 59, 58, 1);
    fill_rect(map, 58, 67, 59, 94, 1);

    fill_rect(map, 1, 48, 12, 49, 1);
    fill_rect(map, 20, 48, 28, 49, 1);
    fill_rect(map, 30, 54, 46, 55, 1);
    fill_rect(map, 59, 44, 78, 45, 1);
    fill_rect(map, 86, 44, 94, 45, 1);

    // Furniture / pillars
    fill_disk(map, 14, 22, 3);
    fill_disk(map, 43, 28, 4);
    fill_disk(map, 44, 75, 4);
    fill_disk(map, 76, 22, 4);
    fill_disk(map, 78, 72, 5);
    fill_rect(map, 10, 70, 18, 78, 1);
}

// Scenario 3: 128x128 Outdoor Boulder Field & Diagonal Canyon
fn void build_boulder_field(los::GridMap* map) {
    clear_map(map, 128, 128);
    // Deterministic pseudo-random boulder placement via LCG
    uint rng = 0x13579BDF;
    for (int i = 0; i < 65; i++) {
        rng = rng * 1664525 + 1013904223;
        int cx = 10 + (int)((rng >> 16) % 108);
        rng = rng * 1664525 + 1013904223;
        int cy = 10 + (int)((rng >> 16) % 108);
        rng = rng * 1664525 + 1013904223;
        int r = 2 + (int)((rng >> 20) % 4);
        // Keep corner spawn/goal zones clear
        if ((cx < 14 && cy < 14) || (cx > 112 && cy > 112) ||
            (cx < 14 && cy > 112) || (cx > 112 && cy < 14)) {
            continue;
        }
        fill_disk(map, cx, cy, r);
    }
    // Two canyon ridges with diagonal passes
    for (int t = 18; t < 78; t++) {
        fill_rect(map, t, 100 - t / 2, t + 1, 102 - t / 2, 1);
    }
    for (int t = 45; t < 110; t++) {
        fill_rect(map, t, 130 - t / 2, t + 1, 132 - t / 2, 1);
    }
}

// Scenario 4: 128x128 Multi-Chicane Robotics Test Arena
fn void build_chicane_arena(los::GridMap* map) {
    clear_map(map, 128, 128);
    for (int k = 0; k < 6; k++) {
        int x = 18 + k * 18;
        if ((k & 1) == 0) {
            fill_rect(map, x, 1, x + 2, 92, 1);
        } else {
            fill_rect(map, x, 34, x + 2, 126, 1);
        }
    }
    // Open diagonal bypass ports in alternating walls
    fill_rect(map, 18, 42, 20, 50, 0);
    fill_rect(map, 54, 58, 56, 66, 0);
    fill_rect(map, 90, 26, 92, 34, 0);
    fill_disk(map, 36, 20, 4);
    fill_disk(map, 72, 102, 4);
    fill_disk(map, 108, 60, 4);
}
