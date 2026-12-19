#include "frontier.h"
#include <math.h>

#define PI_F 3.14159265358979323846

static inline void draw_rect(ExplorationMap *em, int x0, int y0, int x1, int y1, uint8_t val) {
    if (x0 < 0) x0 = 0; if (y0 < 0) y0 = 0;
    if (x1 >= GRID_W) x1 = GRID_W - 1; if (y1 >= GRID_H) y1 = GRID_H - 1;
    for (int y = y0; y <= y1; y++) {
        for (int x = x0; x <= x1; x++) {
            em->ground_truth[y * GRID_W + x] = val;
        }
    }
}

void build_floorplan(int map_id, ExplorationMap *em) {
    for (int i = 0; i < GRID_CELLS; i++) {
        em->ground_truth[i] = 0;
        em->log_odds[i] = 0;
        em->state[i] = CELL_UNKNOWN;
    }

    /* Perimeter walls */
    draw_rect(em, 0, 0, GRID_W - 1, 0, 1);
    draw_rect(em, 0, GRID_H - 1, GRID_W - 1, GRID_H - 1, 1);
    draw_rect(em, 0, 0, 0, GRID_H - 1, 1);
    draw_rect(em, GRID_W - 1, 0, GRID_W - 1, GRID_H - 1, 1);

    if (map_id == 0) {
        /* Multi-room office floorplan with corridors and doorways */
        draw_rect(em, 16, 1, 16, 20, 1);
        draw_rect(em, 16, 10, 16, 13, 0); /* doorway */
        draw_rect(em, 16, 26, 16, 46, 1);
        draw_rect(em, 16, 35, 16, 38, 0); /* doorway */

        draw_rect(em, 1, 22, 28, 22, 1);
        draw_rect(em, 8, 22, 11, 22, 0);  /* doorway */
        draw_rect(em, 21, 22, 24, 22, 0);

        draw_rect(em, 34, 1, 34, 38, 1);
        draw_rect(em, 34, 12, 34, 16, 0);
        draw_rect(em, 34, 28, 34, 32, 0);

        draw_rect(em, 35, 20, 62, 20, 1);
        draw_rect(em, 46, 20, 50, 20, 0);

        /* Interior pillars / desks */
        draw_rect(em, 44, 7, 48, 11, 1);
        draw_rect(em, 46, 32, 51, 37, 1);
        draw_rect(em, 24, 32, 28, 36, 1);

        em->start_x = 8;
        em->start_y = 10;
    } else {
        /* Warehouse bays with central spine corridor & obstacles */
        for (int rx = 10; rx <= 52; rx += 14) {
            draw_rect(em, rx, 5, rx + 2, 18, 1);
            draw_rect(em, rx, 29, rx + 2, 42, 1);
        }
        draw_rect(em, 28, 21, 31, 26, 1);
        draw_rect(em, 56, 12, 59, 34, 1);
        draw_rect(em, 56, 22, 59, 25, 0);

        em->start_x = 5;
        em->start_y = 24;
    }
}

static inline void update_cell_logodds(ExplorationMap *em, int idx, int delta) {
    int v = (int)em->log_odds[idx] + delta;
    if (v > 32) v = 32;
    if (v < -32) v = -32;
    em->log_odds[idx] = (int16_t)v;
    if (v >= 4) em->state[idx] = CELL_OCCUPIED;
    else if (v <= -2) em->state[idx] = CELL_FREE;
}

void raycast_lidar_scan(ExplorationMap *em, int rx, int ry) {
    const int num_beams = 96;
    const double max_range = 17.5;

    update_cell_logodds(em, ry * GRID_W + rx, -8);

    for (int b = 0; b < num_beams; b++) {
        double ang = (2.0 * PI_F * (double)b) / (double)num_beams;
        double dx = cos(ang);
        double dy = sin(ang);

        for (int step = 1; step <= 35; step++) {
            double r = (double)step * 0.5;
            if (r > max_range) break;
            int gx = (int)((double)rx + 0.5 + dx * r);
            int gy = (int)((double)ry + 0.5 + dy * r);
            if (gx < 0 || gx >= GRID_W || gy < 0 || gy >= GRID_H) break;

            int idx = gy * GRID_W + gx;
            if (em->ground_truth[idx]) {
                update_cell_logodds(em, idx, 6);
                break;
            } else {
                update_cell_logodds(em, idx, -3);
            }
        }
    }
}

int estimate_info_gain(const ExplorationMap *em, int cx, int cy) {
    int gain = 0;
    for (int dy = -4; dy <= 4; dy++) {
        int y = cy + dy;
        if (y < 0 || y >= GRID_H) continue;
        for (int dx = -4; dx <= 4; dx++) {
            int x = cx + dx;
            if (x < 0 || x >= GRID_W) continue;
            if (dx * dx + dy * dy <= 18) {
                if (em->state[y * GRID_W + x] == CELL_UNKNOWN) gain++;
            }
        }
    }
    return gain;
}
