module costmap;

import core.simd;
import math_simd;

@nogc nothrow:

enum int GRID_W = 120; // 24.0 m at 0.2 m resolution
enum int GRID_H = 60;  // 12.0 m at 0.2 m resolution
enum float CELL_RES = 0.20f;
enum float INV_RES = 5.0f;
enum int NUM_PEDS = 16;
enum float ROBOT_RADIUS = 0.32f;
enum float PED_RADIUS = 0.28f;

struct Pedestrian {
    float x;
    float y;
    float vx;
    float vy;
    float phase;
}

struct HallWorld {
    // Distance transform grid (meters to nearest static obstacle)
    float[GRID_W * GRID_H] distField;
    ubyte[GRID_W * GRID_H] occGrid;
    Pedestrian[NUM_PEDS] peds;
}

void buildHallCostmap(HallWorld* w) {
    // Clear occupancy
    for (int i = 0; i < GRID_W * GRID_H; ++i) {
        w.occGrid[i] = 0;
        w.distField[i] = 10.0f;
    }

    // Perimeter walls
    for (int x = 0; x < GRID_W; ++x) {
        w.occGrid[x] = 1;
        w.occGrid[(GRID_H - 1) * GRID_W + x] = 1;
    }
    for (int y = 0; y < GRID_H; ++y) {
        w.occGrid[y * GRID_W] = 1;
        w.occGrid[y * GRID_W + (GRID_W - 1)] = 1;
    }

    // Static pillars, benches, and kiosk planters in the pedestrian hall
    void fillBox(int x0, int y0, int x1, int y1) {
        for (int y = y0; y <= y1; ++y) {
            if (y < 0 || y >= GRID_H) continue;
            for (int x = x0; x <= x1; ++x) {
                if (x < 0 || x >= GRID_W) continue;
                w.occGrid[y * GRID_W + x] = 1;
            }
        }
    }

    fillBox(22, 12, 26, 20);  // Kiosk 1
    fillBox(22, 39, 26, 47);  // Kiosk 2
    fillBox(48, 25, 53, 35);  // Central pillar
    fillBox(72, 10, 77, 19);  // Bench A
    fillBox(72, 40, 77, 49);  // Bench B
    fillBox(92, 23, 96, 36);  // Information desk

    // Two-pass Chamfer / Euclidean distance transform approximation
    for (int y = 0; y < GRID_H; ++y) {
        for (int x = 0; x < GRID_W; ++x) {
            int idx = y * GRID_W + x;
            if (w.occGrid[idx] != 0) {
                w.distField[idx] = 0.0f;
            } else {
                float d = 10.0f;
                if (x > 0) {
                    float c = w.distField[idx - 1] + CELL_RES;
                    if (c < d) d = c;
                }
                if (y > 0) {
                    float c = w.distField[idx - GRID_W] + CELL_RES;
                    if (c < d) d = c;
                }
                if (x > 0 && y > 0) {
                    float c = w.distField[idx - GRID_W - 1] + CELL_RES * 1.4142135f;
                    if (c < d) d = c;
                }
                if (x + 1 < GRID_W && y > 0) {
                    float c = w.distField[idx - GRID_W + 1] + CELL_RES * 1.4142135f;
                    if (c < d) d = c;
                }
                w.distField[idx] = d;
            }
        }
    }
    for (int y = GRID_H - 1; y >= 0; --y) {
        for (int x = GRID_W - 1; x >= 0; --x) {
            int idx = y * GRID_W + x;
            float d = w.distField[idx];
            if (x + 1 < GRID_W) {
                float c = w.distField[idx + 1] + CELL_RES;
                if (c < d) d = c;
            }
            if (y + 1 < GRID_H) {
                float c = w.distField[idx + GRID_W] + CELL_RES;
                if (c < d) d = c;
            }
            if (x + 1 < GRID_W && y + 1 < GRID_H) {
                float c = w.distField[idx + GRID_W + 1] + CELL_RES * 1.4142135f;
                if (c < d) d = c;
            }
            if (x > 0 && y + 1 < GRID_H) {
                float c = w.distField[idx + GRID_W - 1] + CELL_RES * 1.4142135f;
                if (c < d) d = c;
            }
            w.distField[idx] = d;
        }
    }

    // Initialize 16 dynamic pedestrians with deterministic crossing & opposing flows
    ulong rng = 0x517CC1B727220A95UL;
    for (int i = 0; i < NUM_PEDS; ++i) {
        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        float px = 3.2f + (cast(float)((rng >> 16) & 0xFFFF) / 65535.0f) * 18.0f;
        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        float py = 1.4f + (cast(float)((rng >> 16) & 0xFFFF) / 65535.0f) * 9.2f;
        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        float ang = (cast(float)((rng >> 16) & 0xFFFF) / 65535.0f) * TWO_PI;
        float spd = 0.75f + 0.55f * (cast(float)(i & 3) / 3.0f);
        w.peds[i].x = px;
        w.peds[i].y = py;
        w.peds[i].vx = cosApprox(ang) * spd;
        w.peds[i].vy = sinApprox(ang) * spd;
        w.peds[i].phase = cast(float)i * 0.41f;
    }
}

void stepPedestrians(HallWorld* w, float dt, float simTime) {
    for (int i = 0; i < NUM_PEDS; ++i) {
        Pedestrian* p = &w.peds[i];
        // Slight sinusoidal crowd weaving
        float steer = 0.18f * sinApprox(simTime * 0.9f + p.phase);
        float c = cosApprox(steer * dt);
        float s = sinApprox(steer * dt);
        float nvx = p.vx * c - p.vy * s;
        float nvy = p.vx * s + p.vy * c;
        p.vx = nvx;
        p.vy = nvy;

        float nx = p.x + p.vx * dt;
        float ny = p.y + p.vy * dt;

        // Bounce cleanly off hall boundaries or static obstacles
        if (nx < 1.0f || nx > 23.0f) {
            p.vx = -p.vx;
            nx = p.x + p.vx * dt;
        }
        if (ny < 1.0f || ny > 11.0f) {
            p.vy = -p.vy;
            ny = p.y + p.vy * dt;
        }
        int gx = cast(int)(nx * INV_RES);
        int gy = cast(int)(ny * INV_RES);
        if (gx >= 0 && gx < GRID_W && gy >= 0 && gy < GRID_H) {
            if (w.distField[gy * GRID_W + gx] < PED_RADIUS + 0.1f) {
                p.vx = -p.vx;
                p.vy = -p.vy;
            } else {
                p.x = nx;
                p.y = ny;
            }
        }
    }
}

pragma(inline, true)
float queryStaticClearance(const(HallWorld)* w, float x, float y) {
    int gx = cast(int)(x * INV_RES);
    int gy = cast(int)(y * INV_RES);
    if (gx < 0 || gx >= GRID_W || gy < 0 || gy >= GRID_H) {
        return -1.0f;
    }
    return w.distField[gy * GRID_W + gx] - ROBOT_RADIUS;
}

/// Evaluate minimum clearance of 4 trajectories simultaneously against static costmap
/// and 16 predicted pedestrians at future time `tLookahead`.
float4 evalClearance4(const(HallWorld)* w, float4 rx, float4 ry, float tLookahead) {
    float4 minClear = splat4(5.0f);
    foreach (lane; 0 .. 4) {
        float sc = queryStaticClearance(w, rx[lane], ry[lane]);
        if (sc < minClear[lane]) minClear[lane] = sc;
    }

    // Vectorized distance check against all 16 pedestrians (4 trajectories in parallel)
    float4 combRad = splat4(ROBOT_RADIUS + PED_RADIUS);
    float4 tVec = splat4(tLookahead);
    for (int i = 0; i < NUM_PEDS; ++i) {
        float px = w.peds[i].x + w.peds[i].vx * tLookahead;
        float py = w.peds[i].y + w.peds[i].vy * tLookahead;
        float4 dx = rx - splat4(px);
        float4 dy = ry - splat4(py);
        float4 d2 = dx * dx + dy * dy;
        float4 dist = sqrt4(d2) - combRad;
        minClear = min4(minClear, dist);
    }
    return minClear;
}
