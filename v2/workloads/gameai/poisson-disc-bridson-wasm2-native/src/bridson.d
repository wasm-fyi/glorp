module bridson;

import math_det;

extern(C) @nogc nothrow:

enum MAX_POINTS = 16384;
enum MAX_GRID_CELLS = 65536;

struct Point2 {
    double x = 0.0;
    double y = 0.0;
}

struct ScatterStats {
    uint count;
    uint attempts;
    uint rejectedMask;
    uint rejectedDist;
    uint gridW;
    uint gridH;
    double minDistObserved;
    uint invariantOk;
}

enum TerrainMask : uint {
    OPEN_MEADOW = 0,
    RIVER_VALLEY = 1,
    CRATER_RIDGE = 2,
    ARCHIPELAGO = 3,
}

bool terrainAllows(TerrainMask mask, double x, double y, double w, double h) {
    final switch (mask) {
        case TerrainMask.OPEN_MEADOW:
            return true;
        case TerrainMask.RIVER_VALLEY: {
            // Winding river carved through the terrain + central lake
            double nx = x / w;
            double ny = y / h;
            double riverY = 0.5 + 0.16 * sin_d(nx * TWO_PI * 1.5 + 0.4);
            double dy = fabs_d(ny - riverY);
            if (dy < 0.065) return false;
            double lx = nx - 0.72;
            double ly = ny - 0.30;
            if (lx * lx + ly * ly < 0.015) return false;
            return true;
        }
        case TerrainMask.CRATER_RIDGE: {
            double dx = (x - w * 0.5) / (w * 0.5);
            double dy = (y - h * 0.5) / (h * 0.5);
            double r2 = dx * dx + dy * dy;
            // Ring-shaped habitable plateau between inner crater and outer cliff
            return r2 >= 0.08 && r2 <= 0.88;
        }
        case TerrainMask.ARCHIPELAGO: {
            double nx = x / w;
            double ny = y / h;
            double d1 = (nx - 0.28) * (nx - 0.28) + (ny - 0.32) * (ny - 0.32);
            double d2 = (nx - 0.70) * (nx - 0.70) + (ny - 0.68) * (ny - 0.68);
            double d3 = (nx - 0.68) * (nx - 0.68) + (ny - 0.26) * (ny - 0.26);
            return d1 < 0.095 || d2 < 0.105 || d3 < 0.055;
        }
    }
}

struct BridsonWorkspace {
    Point2[MAX_POINTS] points;
    int[MAX_POINTS] active;
    int[MAX_GRID_CELLS] grid;
}

__gshared BridsonWorkspace g_ws;

ScatterStats runBridsonScatter(
    double width,
    double height,
    double radius,
    uint kAttempts,
    TerrainMask mask,
    ulong seed
) {
    ScatterStats stats;
    double cellSize = radius * INV_SQRT2;
    uint gw = cast(uint)(width / cellSize) + 1;
    uint gh = cast(uint)(height / cellSize) + 1;
    if (gw * gh > MAX_GRID_CELLS) {
        return stats;
    }

    stats.gridW = gw;
    stats.gridH = gh;
    stats.minDistObserved = width + height;

    uint totalCells = gw * gh;
    for (uint i = 0; i < totalCells; i++) {
        g_ws.grid[i] = -1;
    }

    Rng rng;
    rng.state = seed;

    // Find valid initial dart inside terrain mask
    double sx = width * 0.5;
    double sy = height * 0.5;
    for (uint t = 0; t < 256; t++) {
        double cx = rng.nextRange(0.0, width);
        double cy = rng.nextRange(0.0, height);
        if (terrainAllows(mask, cx, cy, width, height)) {
            sx = cx;
            sy = cy;
            break;
        }
    }

    uint nPoints = 0;
    uint nActive = 0;
    double r2 = radius * radius;

    if (terrainAllows(mask, sx, sy, width, height)) {
        g_ws.points[0] = Point2(sx, sy);
        g_ws.active[0] = 0;
        int gx0 = cast(int)(sx / cellSize);
        int gy0 = cast(int)(sy / cellSize);
        g_ws.grid[cast(uint)gy0 * gw + cast(uint)gx0] = 0;
        nPoints = 1;
        nActive = 1;
    }

    while (nActive > 0 && nPoints < MAX_POINTS) {
        uint pick = rng.nextU32(nActive);
        int baseIdx = g_ws.active[pick];
        Point2 base = g_ws.points[baseIdx];
        bool found = false;

        for (uint attempt = 0; attempt < kAttempts; attempt++) {
            stats.attempts++;
            double angle = rng.nextRange(0.0, TWO_PI);
            // Area-uniform annulus sampling in [r, 2r] or classic uniform radius in [r, 2r]
            double u = rng.next01();
            double dist = fsqrt_d(radius * radius * (1.0 + 3.0 * u));
            double cx = base.x + dist * cos_d(angle);
            double cy = base.y + dist * sin_d(angle);

            if (cx < 0.0 || cx >= width || cy < 0.0 || cy >= height) {
                continue;
            }
            if (!terrainAllows(mask, cx, cy, width, height)) {
                stats.rejectedMask++;
                continue;
            }

            int gx = cast(int)(cx / cellSize);
            int gy = cast(int)(cy / cellSize);

            int minX = gx - 2;
            if (minX < 0) minX = 0;
            int maxX = gx + 2;
            if (maxX >= cast(int)gw) maxX = cast(int)gw - 1;
            int minY = gy - 2;
            if (minY < 0) minY = 0;
            int maxY = gy + 2;
            if (maxY >= cast(int)gh) maxY = cast(int)gh - 1;

            bool ok = true;
            for (int ny = minY; ny <= maxY && ok; ny++) {
                uint rowOff = cast(uint)ny * gw;
                for (int nx = minX; nx <= maxX; nx++) {
                    int nIdx = g_ws.grid[rowOff + cast(uint)nx];
                    if (nIdx >= 0) {
                        Point2 np = g_ws.points[nIdx];
                        double dx = cx - np.x;
                        double dy = cy - np.y;
                        if (dx * dx + dy * dy < r2) {
                            ok = false;
                            stats.rejectedDist++;
                            break;
                        }
                    }
                }
            }

            if (ok) {
                int newIdx = cast(int)nPoints;
                g_ws.points[nPoints] = Point2(cx, cy);
                g_ws.active[nActive] = newIdx;
                g_ws.grid[cast(uint)gy * gw + cast(uint)gx] = newIdx;
                nPoints++;
                nActive++;
                found = true;
                break;
            }
        }

        if (!found) {
            g_ws.active[pick] = g_ws.active[nActive - 1];
            nActive--;
        }
    }

    stats.count = nPoints;

    // Verify blue-noise minimum separation invariant via spatial grid 5x5 check
    double minD2 = 1e30;
    uint violations = 0;
    for (uint i = 0; i < nPoints; i++) {
        Point2 p = g_ws.points[i];
        int gx = cast(int)(p.x / cellSize);
        int gy = cast(int)(p.y / cellSize);
        int minX = gx - 2 < 0 ? 0 : gx - 2;
        int maxX = gx + 2 >= cast(int)gw ? cast(int)gw - 1 : gx + 2;
        int minY = gy - 2 < 0 ? 0 : gy - 2;
        int maxY = gy + 2 >= cast(int)gh ? cast(int)gh - 1 : gy + 2;

        for (int ny = minY; ny <= maxY; ny++) {
            uint rowOff = cast(uint)ny * gw;
            for (int nx = minX; nx <= maxX; nx++) {
                int j = g_ws.grid[rowOff + cast(uint)nx];
                if (j > cast(int)i) {
                    Point2 q = g_ws.points[j];
                    double dx = p.x - q.x;
                    double dy = p.y - q.y;
                    double d2 = dx * dx + dy * dy;
                    if (d2 < minD2) minD2 = d2;
                    if (d2 + 1e-9 < r2) violations++;
                }
            }
        }
    }

    stats.minDistObserved = nPoints > 1 ? fsqrt_d(minD2) : 0.0;
    stats.invariantOk = (violations == 0 && nPoints > 0) ? 1 : 0;
    return stats;
}
