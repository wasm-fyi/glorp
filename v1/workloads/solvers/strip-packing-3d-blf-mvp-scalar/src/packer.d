module packer;

import simd_aabb;

@nogc nothrow:

enum size_t MAX_BOXES = 256;
enum size_t MAX_EPS = 1024;

/// Cargo item with dimensions (w, d, h) and 6-bit orientation mask:
/// bit 0: (w,d,h), bit 1: (d,w,h), bit 2: (w,h,d),
/// bit 3: (h,w,d), bit 4: (d,h,w), bit 5: (h,d,w).
struct CargoBox {
    int id;
    int w;
    int d;
    int h;
    uint rotMask;
    int weight;
}

struct ExtremePoint {
    int x;
    int y;
    int z;
    int rsx; // residual free span along +X
    int rsy; // residual free span along +Y
    int rsz; // residual free span along +Z
}

struct PlacedBox {
    int id;
    int x0, y0, z0;
    int x1, y1, z1;
    int orient;
}

struct PackProblem {
    int contW;
    int contD;
    int contH;      // max height limit (strip packing ceiling)
    int minSupportPct; // e.g., 70 means >= 70% base area supported
    int numBoxes;
    CargoBox[MAX_BOXES] boxes;
}

struct PackResult {
    int packedCount;
    int usedHeight;
    long packedVolume;
    long containerVolumeUsed;
    bool valid;
    PlacedBox[MAX_BOXES] placed;
}

struct PackerWorkspace {
    PlacedSoA soa;
    ExtremePoint[MAX_EPS] eps;
    int numEps;
    CargoBox[MAX_BOXES] sorted;
}

pragma(inline, true)
void orientedDims(const(CargoBox)* b, int orient, int* ow, int* od, int* oh) {
    final switch (orient) {
        case 0: *ow = b.w; *od = b.d; *oh = b.h; break;
        case 1: *ow = b.d; *od = b.w; *oh = b.h; break;
        case 2: *ow = b.w; *od = b.h; *oh = b.d; break;
        case 3: *ow = b.h; *od = b.w; *oh = b.d; break;
        case 4: *ow = b.d; *od = b.h; *oh = b.w; break;
        case 5: *ow = b.h; *od = b.d; *oh = b.w; break;
    }
}

void sortBoxesForPacking(CargoBox* arr, int n) {
    // Insertion sort by (weight desc, volume desc, max-dim desc, id asc)
    for (int i = 1; i < n; ++i) {
        CargoBox key = arr[i];
        long kv = cast(long) key.w * cast(long) key.d * cast(long) key.h;
        int j = i - 1;
        while (j >= 0) {
            long jv = cast(long) arr[j].w * cast(long) arr[j].d * cast(long) arr[j].h;
            bool swapIt = false;
            if (arr[j].weight < key.weight) swapIt = true;
            else if (arr[j].weight == key.weight && jv < kv) swapIt = true;
            else if (arr[j].weight == key.weight && jv == kv && arr[j].id > key.id) swapIt = true;
            if (!swapIt) break;
            arr[j + 1] = arr[j];
            --j;
        }
        arr[j + 1] = key;
    }
}

void addExtremePoint(PackerWorkspace* ws, int contW, int contD, int contH, int x, int y, int z) {
    if (x < 0 || y < 0 || z < 0 || x >= contW || y >= contD || z >= contH) return;
    // Deduplicate
    for (int i = 0; i < ws.numEps; ++i) {
        if (ws.eps[i].x == x && ws.eps[i].y == y && ws.eps[i].z == z) {
            return;
        }
    }
    // Check if strictly inside any placed box
    for (int i = 0; i < ws.soa.count; ++i) {
        if (x >= ws.soa.x0[i] && x < ws.soa.x1[i] &&
            y >= ws.soa.y0[i] && y < ws.soa.y1[i] &&
            z >= ws.soa.z0[i] && z < ws.soa.z1[i]) {
            return;
        }
    }
    if (ws.numEps < cast(int) MAX_EPS) {
        ws.eps[ws.numEps] = ExtremePoint(x, y, z, contW - x, contD - y, contH - z);
        ws.numEps++;
    }
}

void updateResidualSpans(PackerWorkspace* ws, int contW, int contD, int contH) {
    for (int e = 0; e < ws.numEps; ++e) {
        int ex = ws.eps[e].x;
        int ey = ws.eps[e].y;
        int ez = ws.eps[e].z;
        int rx = contW - ex;
        int ry = contD - ey;
        int rz = contH - ez;

        for (int i = 0; i < ws.soa.count; ++i) {
            // Ray +X from (ex, ey, ez)
            if (ws.soa.x0[i] >= ex &&
                ey >= ws.soa.y0[i] && ey < ws.soa.y1[i] &&
                ez >= ws.soa.z0[i] && ez < ws.soa.z1[i]) {
                int d = ws.soa.x0[i] - ex;
                if (d < rx) rx = d;
            }
            // Ray +Y
            if (ws.soa.y0[i] >= ey &&
                ex >= ws.soa.x0[i] && ex < ws.soa.x1[i] &&
                ez >= ws.soa.z0[i] && ez < ws.soa.z1[i]) {
                int d = ws.soa.y0[i] - ey;
                if (d < ry) ry = d;
            }
            // Ray +Z
            if (ws.soa.z0[i] >= ez &&
                ex >= ws.soa.x0[i] && ex < ws.soa.x1[i] &&
                ey >= ws.soa.y0[i] && ey < ws.soa.y1[i]) {
                int d = ws.soa.z0[i] - ez;
                if (d < rz) rz = d;
            }
        }
        ws.eps[e].rsx = rx;
        ws.eps[e].rsy = ry;
        ws.eps[e].rsz = rz;
    }

    // Remove zero-volume EPs and sort in BLF order (z asc, y asc, x asc)
    int keep = 0;
    for (int e = 0; e < ws.numEps; ++e) {
        if (ws.eps[e].rsx > 0 && ws.eps[e].rsy > 0 && ws.eps[e].rsz > 0) {
            ws.eps[keep++] = ws.eps[e];
        }
    }
    ws.numEps = keep;

    for (int i = 1; i < ws.numEps; ++i) {
        ExtremePoint key = ws.eps[i];
        int j = i - 1;
        while (j >= 0) {
            bool greater = false;
            if (ws.eps[j].z > key.z) greater = true;
            else if (ws.eps[j].z == key.z && ws.eps[j].y > key.y) greater = true;
            else if (ws.eps[j].z == key.z && ws.eps[j].y == key.y && ws.eps[j].x > key.x) greater = true;
            if (!greater) break;
            ws.eps[j + 1] = ws.eps[j];
            --j;
        }
        ws.eps[j + 1] = key;
    }
}

/// Generates Crainic-Perboli-Tadei extreme points by projecting the 3 faces of the
/// newly placed box (x0..x1, y0..y1, z0..z1) onto existing boxes and container walls.
void generateNewExtremePoints(PackerWorkspace* ws, const(PackProblem)* prob,
                              int x0, int y0, int z0, int x1, int y1, int z1) {
    // 6 cardinal projection tracks initialized to container walls (0)
    int maxYx = 0, maxZx = 0;
    int maxXy = 0, maxZy = 0;
    int maxXz = 0, maxYz = 0;

    // 1. From (x1, y0, z0): project back along -Y and -Z
    // 2. From (x0, y1, z0): project back along -X and -Z
    // 3. From (x0, y0, z1): project back along -X and -Y
    for (int i = 0; i < ws.soa.count - 1; ++i) {
        int bx0 = ws.soa.x0[i], bx1 = ws.soa.x1[i];
        int by0 = ws.soa.y0[i], by1 = ws.soa.y1[i];
        int bz0 = ws.soa.z0[i], bz1 = ws.soa.z1[i];

        // Projections from corner (x1, y0, z0)
        if (x1 >= bx0 && x1 < bx1) {
            if (by1 <= y0 && z0 >= bz0 && z0 < bz1 && by1 > maxYx) maxYx = by1;
            if (bz1 <= z0 && y0 >= by0 && y0 < by1 && bz1 > maxZx) maxZx = bz1;
        }
        // Projections from corner (x0, y1, z0)
        if (y1 >= by0 && y1 < by1) {
            if (bx1 <= x0 && z0 >= bz0 && z0 < bz1 && bx1 > maxXy) maxXy = bx1;
            if (bz1 <= z0 && x0 >= bx0 && x0 < bx1 && bz1 > maxZy) maxZy = bz1;
        }
        // Projections from corner (x0, y0, z1)
        if (z1 >= bz0 && z1 < bz1) {
            if (bx1 <= x0 && y0 >= by0 && y0 < by1 && bx1 > maxXz) maxXz = bx1;
            if (by1 <= y0 && x0 >= bx0 && x0 < bx1 && by1 > maxYz) maxYz = by1;
        }
    }

    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x1, y0, z0);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x1, maxYx, z0);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x1, y0, maxZx);

    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x0, y1, z0);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, maxXy, y1, z0);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x0, y1, maxZy);

    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x0, y0, z1);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, maxXz, y0, z1);
    addExtremePoint(ws, prob.contW, prob.contD, prob.contH, x0, maxYz, z1);

    updateResidualSpans(ws, prob.contW, prob.contD, prob.contH);
}

bool verifyPacking(const(PackProblem)* prob, const(PackResult)* res) {
    if (res.packedCount < 0 || res.packedCount > prob.numBoxes) return false;
    for (int i = 0; i < res.packedCount; ++i) {
        auto p = &res.placed[i];
        if (p.x0 < 0 || p.y0 < 0 || p.z0 < 0) return false;
        if (p.x1 > prob.contW || p.y1 > prob.contD || p.z1 > prob.contH) return false;
        if (p.x1 <= p.x0 || p.y1 <= p.y0 || p.z1 <= p.z0) return false;

        // Pairwise non-overlap check
        for (int j = i + 1; j < res.packedCount; ++j) {
            auto q = &res.placed[j];
            if (p.x0 < q.x1 && q.x0 < p.x1 &&
                p.y0 < q.y1 && q.y0 < p.y1 &&
                p.z0 < q.z1 && q.z0 < p.z1) {
                return false;
            }
        }
        // Stability support check
        if (p.z0 > 0) {
            long area = cast(long)(p.x1 - p.x0) * cast(long)(p.y1 - p.y0);
            long sup = 0;
            for (int j = 0; j < res.packedCount; ++j) {
                if (i == j) continue;
                auto q = &res.placed[j];
                if (q.z1 == p.z0) {
                    int dx = (p.x1 < q.x1 ? p.x1 : q.x1) - (p.x0 > q.x0 ? p.x0 : q.x0);
                    int dy = (p.y1 < q.y1 ? p.y1 : q.y1) - (p.y0 > q.y0 ? p.y0 : q.y0);
                    if (dx > 0 && dy > 0) sup += cast(long) dx * cast(long) dy;
                }
            }
            if (sup * 100 < area * cast(long) prob.minSupportPct) {
                return false;
            }
        }
    }
    return true;
}

void solveExtremePointBLF(PackerWorkspace* ws, const(PackProblem)* prob, PackResult* res) {
    ws.soa.count = 0;
    ws.numEps = 1;
    ws.eps[0] = ExtremePoint(0, 0, 0, prob.contW, prob.contD, prob.contH);

    const int n = prob.numBoxes;
    for (int i = 0; i < n; ++i) {
        ws.sorted[i] = prob.boxes[i];
    }
    sortBoxesForPacking(ws.sorted.ptr, n);

    res.packedCount = 0;
    res.usedHeight = 0;
    res.packedVolume = 0;

    for (int bi = 0; bi < n; ++bi) {
        const(CargoBox)* box = &ws.sorted[bi];

        int bestEp = -1;
        int bestOrient = -1;
        long bestScore = long.max;
        int bestW = 0, bestD = 0, bestH = 0;

        for (int ei = 0; ei < ws.numEps; ++ei) {
            int ex = ws.eps[ei].x;
            int ey = ws.eps[ei].y;
            int ez = ws.eps[ei].z;

            // Lower bound on score: BLF height/y/x cannot beat ez*1M
            long zFloor = cast(long) ez * 1_000_000L;
            if (zFloor > bestScore) break; // EPs are sorted by z asc

            for (int ori = 0; ori < 6; ++ori) {
                if (((box.rotMask >> ori) & 1u) == 0) continue;
                int ow, od, oh;
                orientedDims(box, ori, &ow, &od, &oh);

                if (ow > ws.eps[ei].rsx || od > ws.eps[ei].rsy || oh > ws.eps[ei].rsz) continue;
                int nx1 = ex + ow;
                int ny1 = ey + od;
                int nz1 = ez + oh;
                if (nx1 > prob.contW || ny1 > prob.contD || nz1 > prob.contH) continue;

                if (hasOverlapSIMD(&ws.soa, ex, ey, ez, nx1, ny1, nz1)) continue;

                long baseArea = cast(long) ow * cast(long) od;
                long supArea = computeSupportAreaSIMD(&ws.soa, ex, ey, ez, nx1, ny1);
                if (ez > 0 && supArea * 100 < baseArea * cast(long) prob.minSupportPct) {
                    continue;
                }

                // Merit score: minimize resulting top height nz1, then z, then y, then x,
                // tie-break by tighter residual fit & higher support percentage.
                long resWaste = cast(long)(ws.eps[ei].rsx - ow) +
                                cast(long)(ws.eps[ei].rsy - od) +
                                cast(long)(ws.eps[ei].rsz - oh);
                long supBonus = (supArea * 100) / baseArea;
                long score = cast(long) nz1 * 1_000_000L +
                             cast(long) ez * 100_000L +
                             cast(long) ey * 1_000L +
                             cast(long) ex * 10L +
                             resWaste - supBonus;

                if (score < bestScore) {
                    bestScore = score;
                    bestEp = ei;
                    bestOrient = ori;
                    bestW = ow;
                    bestD = od;
                    bestH = oh;
                }
            }
        }

        if (bestEp >= 0) {
            int px = ws.eps[bestEp].x;
            int py = ws.eps[bestEp].y;
            int pz = ws.eps[bestEp].z;
            int px1 = px + bestW;
            int py1 = py + bestD;
            int pz1 = pz + bestH;

            int idx = ws.soa.count;
            ws.soa.x0[idx] = px;
            ws.soa.y0[idx] = py;
            ws.soa.z0[idx] = pz;
            ws.soa.x1[idx] = px1;
            ws.soa.y1[idx] = py1;
            ws.soa.z1[idx] = pz1;
            ws.soa.count = idx + 1;

            res.placed[res.packedCount] = PlacedBox(box.id, px, py, pz, px1, py1, pz1, bestOrient);
            res.packedCount++;
            if (pz1 > res.usedHeight) res.usedHeight = pz1;
            res.packedVolume += cast(long) bestW * cast(long) bestD * cast(long) bestH;

            generateNewExtremePoints(ws, prob, px, py, pz, px1, py1, pz1);
        }
    }

    res.containerVolumeUsed = cast(long) prob.contW * cast(long) prob.contD * cast(long) res.usedHeight;
    res.valid = verifyPacking(prob, res);
}
