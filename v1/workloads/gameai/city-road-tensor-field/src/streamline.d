module streamline;

import math_det;
import tensor_field;

@nogc nothrow:

enum int MAX_STREAMLINES = 1024;
enum int MAX_SL_POINTS = 65536;
enum int MAX_SEEDS = 16384;
enum int MAX_TRACE_HALF = 320;
enum int SL_GRID_N = 96;
enum int SL_GRID_CELLS = SL_GRID_N * SL_GRID_N;

struct StreamlineInfo {
    int pointStart;
    int pointCount;
    ubyte family;    // 0 = major, 1 = minor
    ubyte hierarchy; // 0 = arterial, 1 = local
}

struct SeedPoint {
    double x = 0.0;
    double y = 0.0;
    double priority = 0.0;
    ubyte family = 0;
    ubyte hierarchy = 0;
}

struct StreamlineParams {
    double arterialStep = 12.0;
    double arterialSep = 62.0;
    double arterialTest = 38.0;
    int arterialSeedInterval = 4;

    double localStep = 10.0;
    double localSep = 30.0;
    double localTest = 19.0;
    int localSeedInterval = 3;
    double localDensityThreshold = 0.30;

    int maxArterials = 140;
    int maxTotalStreamlines = 260;
    int maxStepsPerDir = 120;
}

struct StreamlineState {
    int slCount;
    int ptCount;
    StreamlineInfo[MAX_STREAMLINES] lines;
    Vec2[MAX_SL_POINTS] points;
    int[MAX_SL_POINTS] ptLineId;

    // Separate spatial occupancy grids for major (0) and minor (1) families
    // so orthogonal intersections are allowed while parallel streets maintain d_sep/d_test.
    int[SL_GRID_CELLS][2] gridHead;
    int[MAX_SL_POINTS] gridNext;

    // Max-heap priority seed queue
    int heapSize;
    SeedPoint[MAX_SEEDS] heap;

    // Scratch buffers for bi-directional streamline assembly
    Vec2[MAX_TRACE_HALF] tmpFwd;
    Vec2[MAX_TRACE_HALF] tmpBwd;
}

void resetStreamlineState(ref StreamlineState st) pure @trusted {
    st.slCount = 0;
    st.ptCount = 0;
    st.heapSize = 0;
    for (int fam = 0; fam < 2; fam++) {
        for (int i = 0; i < SL_GRID_CELLS; i++) {
            st.gridHead[fam][i] = -1;
        }
    }
}

private int slGridCell(ref const TensorField f, double x, double y, out int cx, out int cy) pure @safe {
    cx = clampInt(cast(int)((x / f.width) * SL_GRID_N), 0, SL_GRID_N - 1);
    cy = clampInt(cast(int)((y / f.height) * SL_GRID_N), 0, SL_GRID_N - 1);
    return cy * SL_GRID_N + cx;
}

private void slGridInsert(ref StreamlineState st, ref const TensorField f, ubyte family, int ptIdx) pure @safe {
    int cx, cy;
    int cell = slGridCell(f, st.points[ptIdx].x, st.points[ptIdx].y, cx, cy);
    st.gridNext[ptIdx] = st.gridHead[family][cell];
    st.gridHead[family][cell] = ptIdx;
}

// Check if (x, y) is strictly further than minDist from all existing points in the same family.
private bool slIsFarEnough(
    ref const StreamlineState st, ref const TensorField f,
    ubyte family, double x, double y, double minDist
) pure @safe {
    double minDistSq = minDist * minDist;
    double cellW = f.width / SL_GRID_N;
    double cellH = f.height / SL_GRID_N;
    int radX = cast(int)(minDist / cellW) + 1;
    int radY = cast(int)(minDist / cellH) + 1;

    int cx, cy;
    slGridCell(f, x, y, cx, cy);

    int x0 = maxInt(0, cx - radX);
    int x1 = minInt(SL_GRID_N - 1, cx + radX);
    int y0 = maxInt(0, cy - radY);
    int y1 = minInt(SL_GRID_N - 1, cy + radY);

    for (int gy = y0; gy <= y1; gy++) {
        int row = gy * SL_GRID_N;
        for (int gx = x0; gx <= x1; gx++) {
            int idx = st.gridHead[family][row + gx];
            while (idx >= 0) {
                double dx = st.points[idx].x - x;
                double dy = st.points[idx].y - y;
                if (dx * dx + dy * dy < minDistSq) {
                    return false;
                }
                idx = st.gridNext[idx];
            }
        }
    }
    return true;
}

// Binary max-heap operations for priority seed queue
void pushSeed(ref StreamlineState st, SeedPoint s) pure @safe {
    if (st.heapSize >= MAX_SEEDS) return;
    int i = st.heapSize++;
    st.heap[i] = s;
    while (i > 0) {
        int parent = (i - 1) >> 1;
        if (st.heap[parent].priority >= st.heap[i].priority) break;
        SeedPoint tmp = st.heap[parent];
        st.heap[parent] = st.heap[i];
        st.heap[i] = tmp;
        i = parent;
    }
}

bool popSeed(ref StreamlineState st, out SeedPoint outSeed) pure @safe {
    if (st.heapSize <= 0) {
        outSeed = SeedPoint.init;
        return false;
    }
    outSeed = st.heap[0];
    st.heapSize--;
    if (st.heapSize > 0) {
        st.heap[0] = st.heap[st.heapSize];
        int i = 0;
        while (true) {
            int l = (i << 1) + 1;
            int r = l + 1;
            int largest = i;
            if (l < st.heapSize && st.heap[l].priority > st.heap[largest].priority) {
                largest = l;
            }
            if (r < st.heapSize && st.heap[r].priority > st.heap[largest].priority) {
                largest = r;
            }
            if (largest == i) break;
            SeedPoint tmp = st.heap[i];
            st.heap[i] = st.heap[largest];
            st.heap[largest] = tmp;
            i = largest;
        }
    }
    return true;
}

// Genuine 4th-order Runge-Kutta (RK4) hyperstreamline integration step
// with sign-consistent eigenvector alignment at every intermediate stage.
private bool rk4Step(
    ref const TensorField f, Vec2 pos, Vec2 prevDir,
    bool isMajor, double h,
    out Vec2 nextPos, out Vec2 nextDir
) pure @safe {
    Vec2 k1, k2, k3, k4;
    if (!sampleEigenDirAligned(f, pos.x, pos.y, isMajor, prevDir, k1)) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }

    Vec2 p2 = Vec2(pos.x + 0.5 * h * k1.x, pos.y + 0.5 * h * k1.y);
    if (!sampleEigenDirAligned(f, p2.x, p2.y, isMajor, k1, k2)) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }

    Vec2 p3 = Vec2(pos.x + 0.5 * h * k2.x, pos.y + 0.5 * h * k2.y);
    if (!sampleEigenDirAligned(f, p3.x, p3.y, isMajor, k2, k3)) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }

    Vec2 p4 = Vec2(pos.x + h * k3.x, pos.y + h * k3.y);
    if (!sampleEigenDirAligned(f, p4.x, p4.y, isMajor, k3, k4)) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }

    Vec2 avg = Vec2(
        (k1.x + 2.0 * k2.x + 2.0 * k3.x + k4.x) * (1.0 / 6.0),
        (k1.y + 2.0 * k2.y + 2.0 * k3.y + k4.y) * (1.0 / 6.0)
    );
    double avgLenSq = vLenSq(avg);
    if (avgLenSq < 0.04) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }
    nextDir = vNorm(avg);
    // Guard against sudden reversal near a tensor singularity
    if (vDot(nextDir, prevDir) < 0.15) {
        nextPos = pos;
        nextDir = prevDir;
        return false;
    }
    nextPos = Vec2(pos.x + h * nextDir.x, pos.y + h * nextDir.y);
    return true;
}

// Clip a segment [insidePt, outsidePt] to the domain box [margin, w-margin] x [margin, h-margin].
private Vec2 clipToDomain(ref const TensorField f, Vec2 a, Vec2 b) pure @safe {
    double minX = f.margin;
    double maxX = f.width - f.margin;
    double minY = f.margin;
    double maxY = f.height - f.margin;

    double dx = b.x - a.x;
    double dy = b.y - a.y;
    double tBest = 1.0;

    if (b.x < minX && dx < -1e-12) tBest = minDet(tBest, (minX - a.x) / dx);
    if (b.x > maxX && dx >  1e-12) tBest = minDet(tBest, (maxX - a.x) / dx);
    if (b.y < minY && dy < -1e-12) tBest = minDet(tBest, (minY - a.y) / dy);
    if (b.y > maxY && dy >  1e-12) tBest = minDet(tBest, (maxY - a.y) / dy);

    tBest = clampDet(tBest, 0.0, 1.0);
    return Vec2(
        clampDet(a.x + tBest * dx, minX, maxX),
        clampDet(a.y + tBest * dy, minY, maxY)
    );
}

// Trace one half-branch (forward or backward) from startPos along initDir.
private int traceOneDirection(
    ref const StreamlineState st, ref const TensorField f,
    Vec2 startPos, Vec2 initDir,
    ubyte family, ubyte hierarchy,
    double stepSize, double dTest, int maxSteps,
    Vec2* outBuf
) pure @trusted {
    bool isMajor = (family == 0);
    Vec2 pos = startPos;
    Vec2 dir = initDir;
    int count = 0;
    double selfLoopSq = (dTest * 0.75) * (dTest * 0.75);
    int limit = minInt(maxSteps, MAX_TRACE_HALF);

    for (int step = 0; step < limit; step++) {
        Vec2 nextPos, nextDir;
        if (!rk4Step(f, pos, dir, isMajor, stepSize, nextPos, nextDir)) {
            break;
        }

        // Domain boundary check with exact clipping
        if (!isInsideDomain(f, nextPos.x, nextPos.y)) {
            Vec2 clipped = clipToDomain(f, pos, nextPos);
            if (vDistSq(pos, clipped) > 1.0 && count < limit) {
                outBuf[count++] = clipped;
            }
            break;
        }

        // River crossing & bridge gating
        if (isInRiver(f, nextPos.x, nextPos.y)) {
            // Only arterial roads inside a bridge corridor may cross the river
            if (hierarchy != 0 || !isBridgeCorridor(f, nextPos.x)) {
                break;
            }
        }

        // Same-family minimum separation check (d_test)
        if (!slIsFarEnough(st, f, family, nextPos.x, nextPos.y, dTest)) {
            // Add final point to approach intersection cleanly if still not overlapping too closely
            if (slIsFarEnough(st, f, family, nextPos.x, nextPos.y, dTest * 0.45) && count < limit) {
                outBuf[count++] = nextPos;
            }
            break;
        }

        // Self-loop check against earlier points on this same half-branch
        bool looped = false;
        if (count > 8) {
            for (int k = 0; k < count - 6; k++) {
                if (vDistSq(outBuf[k], nextPos) < selfLoopSq) {
                    looped = true;
                    break;
                }
            }
        }
        if (looped) {
            if (count < limit) outBuf[count++] = nextPos;
            break;
        }

        // Also check looping back near startPos
        if (count > 8 && vDistSq(startPos, nextPos) < selfLoopSq) {
            if (count < limit) outBuf[count++] = startPos;
            break;
        }

        outBuf[count++] = nextPos;
        pos = nextPos;
        dir = nextDir;
    }

    return count;
}

// Trace a complete bi-directional streamline from seed, register it, and enqueue perpendicular/offset seeds.
private bool traceAndRegisterStreamline(
    ref StreamlineState st, ref const TensorField f,
    ref const StreamlineParams cfg,
    SeedPoint seed,
    double stepSize, double dSep, double dTest, int seedInterval
) pure @trusted {
    if (st.slCount >= MAX_STREAMLINES) return false;
    if (!isInsideDomain(f, seed.x, seed.y)) return false;
    if (isInRiver(f, seed.x, seed.y)) return false;
    if (!slIsFarEnough(st, f, seed.family, seed.x, seed.y, dSep)) return false;

    bool isMajor = (seed.family == 0);
    Tensor2 t0 = sampleTensor(f, seed.x, seed.y);
    Vec2 dir0;
    if (!extractEigenDir(t0, isMajor, dir0)) return false;

    Vec2 startPos = Vec2(seed.x, seed.y);
    int nFwd = traceOneDirection(
        st, f, startPos, dir0,
        seed.family, seed.hierarchy,
        stepSize, dTest, cfg.maxStepsPerDir,
        st.tmpFwd.ptr
    );
    int nBwd = traceOneDirection(
        st, f, startPos, Vec2(-dir0.x, -dir0.y),
        seed.family, seed.hierarchy,
        stepSize, dTest, cfg.maxStepsPerDir,
        st.tmpBwd.ptr
    );

    int totalPts = nBwd + 1 + nFwd;
    if (totalPts < 4) return false;
    if (st.ptCount + totalPts > MAX_SL_POINTS) return false;

    int lineId = st.slCount;
    int startIdx = st.ptCount;

    // Emit backward points in reverse order, then seed, then forward points
    for (int i = nBwd - 1; i >= 0; i--) {
        int idx = st.ptCount++;
        st.points[idx] = st.tmpBwd[i];
        st.ptLineId[idx] = lineId;
        slGridInsert(st, f, seed.family, idx);
    }
    {
        int idx = st.ptCount++;
        st.points[idx] = startPos;
        st.ptLineId[idx] = lineId;
        slGridInsert(st, f, seed.family, idx);
    }
    for (int i = 0; i < nFwd; i++) {
        int idx = st.ptCount++;
        st.points[idx] = st.tmpFwd[i];
        st.ptLineId[idx] = lineId;
        slGridInsert(st, f, seed.family, idx);
    }

    StreamlineInfo info;
    info.pointStart = startIdx;
    info.pointCount = totalPts;
    info.family = seed.family;
    info.hierarchy = seed.hierarchy;
    st.lines[st.slCount++] = info;

    // Enqueue candidate seeds along the newly traced streamline:
    // 1. Orthogonal family seed directly on the streamline (encourages natural crossings)
    // 2. Parallel same-family seeds offset at +/- (dSep * 1.12)
    ubyte otherFamily = cast(ubyte)(1 - seed.family);
    double offsetDist = dSep * 1.12;
    double basePrio = seed.hierarchy == 0 ? 10.0 : 2.0;

    for (int i = 2; i < totalPts - 2; i += seedInterval) {
        Vec2 p = st.points[startIdx + i];
        Vec2 prev = st.points[startIdx + i - 1];
        Vec2 next = st.points[startIdx + i + 1];
        Vec2 tang = vNorm(vSub(next, prev));
        Vec2 normal = vPerp(tang);

        double dens = zoningDensity(f, p.x, p.y);

        // Orthogonal family seed
        if (!isInRiver(f, p.x, p.y)) {
            SeedPoint sOrth;
            sOrth.x = p.x;
            sOrth.y = p.y;
            sOrth.family = otherFamily;
            sOrth.hierarchy = seed.hierarchy;
            sOrth.priority = basePrio + dens * 2.0 + 0.5;
            pushSeed(st, sOrth);
        }

        // Parallel offset seeds on both sides
        for (int side = -1; side <= 1; side += 2) {
            double ox = p.x + cast(double)side * offsetDist * normal.x;
            double oy = p.y + cast(double)side * offsetDist * normal.y;
            if (isInsideDomain(f, ox, oy) && !isInRiver(f, ox, oy)) {
                if (seed.hierarchy == 1 && zoningDensity(f, ox, oy) < cfg.localDensityThreshold) {
                    continue;
                }
                SeedPoint sPar;
                sPar.x = ox;
                sPar.y = oy;
                sPar.family = seed.family;
                sPar.hierarchy = seed.hierarchy;
                sPar.priority = basePrio + zoningDensity(f, ox, oy) * 1.5;
                pushSeed(st, sPar);
            }
        }
    }

    return true;
}

// Run two-pass hyperstreamline generation:
// Pass 1: Arterial boulevard network across full city.
// Pass 2: Higher-density local cross-street fill inside urban cores & midtown.
void generateRoadStreamlines(
    ref StreamlineState st,
    ref const TensorField f,
    ref const StreamlineParams cfg,
    ref SplitMix64 rng
) pure @trusted {
    resetStreamlineState(st);

    // Seed arterial network around radial centers and grid anchors
    for (int i = 0; i < f.radialCount; i++) {
        auto r = f.radials[i];
        // Ring of seeds outside coreRadius so radial spokes & rings both emerge
        double rad = sqrtDet(r.coreRadiusSq) + 16.0;
        for (int k = 0; k < 4; k++) {
            double ang = cast(double)k * HALF_PI + 0.35;
            double sx = r.cx + rad * cosDet(ang);
            double sy = r.cy + rad * sinDet(ang);
            if (isInsideDomain(f, sx, sy) && !isInRiver(f, sx, sy)) {
                pushSeed(st, SeedPoint(sx, sy, 20.0 + rng.nextDouble(), 0, 0));
                pushSeed(st, SeedPoint(sx, sy, 19.5 + rng.nextDouble(), 1, 0));
            }
        }
    }

    // Add distributed domain anchor seeds so both sides of a river & outer districts get full coverage
    int gridN = 5;
    for (int gy = 0; gy < gridN; gy++) {
        for (int gx = 0; gx < gridN; gx++) {
            double sx = f.margin + (f.width - 2.0 * f.margin) * (cast(double)gx + 0.5) / cast(double)gridN;
            double sy = f.margin + (f.height - 2.0 * f.margin) * (cast(double)gy + 0.5) / cast(double)gridN;
            sx += rng.nextRange(-12.0, 12.0);
            sy += rng.nextRange(-12.0, 12.0);
            if (isInsideDomain(f, sx, sy) && !isInRiver(f, sx, sy)) {
                double p = 12.0 + zoningDensity(f, sx, sy) * 4.0 + rng.nextDouble() * 0.5;
                pushSeed(st, SeedPoint(sx, sy, p, 0, 0));
                pushSeed(st, SeedPoint(sx, sy, p - 0.25, 1, 0));
            }
        }
    }

    // Pass 1: Arterial road network
    SeedPoint seed;
    while (st.slCount < cfg.maxArterials && popSeed(st, seed)) {
        traceAndRegisterStreamline(
            st, f, cfg, seed,
            cfg.arterialStep, cfg.arterialSep, cfg.arterialTest, cfg.arterialSeedInterval
        );
    }

    // Clear leftover arterial seeds before local street pass
    st.heapSize = 0;

    // Pass 2: Seed denser local streets along arterial points in dense districts
    int arterialCount = st.slCount;
    for (int li = 0; li < arterialCount; li++) {
        auto info = st.lines[li];
        ubyte otherFam = cast(ubyte)(1 - info.family);
        for (int k = 3; k < info.pointCount - 3; k += 4) {
            Vec2 p = st.points[info.pointStart + k];
            double dens = zoningDensity(f, p.x, p.y);
            if (dens < cfg.localDensityThreshold) continue;
            if (isInRiverExpanded(f, p.x, p.y, 10.0)) continue;

            Vec2 prev = st.points[info.pointStart + k - 1];
            Vec2 next = st.points[info.pointStart + k + 1];
            Vec2 normal = vPerp(vNorm(vSub(next, prev)));

            // Push perpendicular local street seed and parallel local street seeds
            pushSeed(st, SeedPoint(p.x, p.y, 5.0 + dens * 3.0 + rng.nextDouble() * 0.2, otherFam, 1));
            double off = cfg.localSep * 1.05;
            double ox = p.x + off * normal.x;
            double oy = p.y + off * normal.y;
            if (isInsideDomain(f, ox, oy) && !isInRiverExpanded(f, ox, oy, 10.0)) {
                pushSeed(st, SeedPoint(ox, oy, 4.0 + dens * 2.5 + rng.nextDouble() * 0.2, info.family, 1));
            }
        }
    }

    while (st.slCount < cfg.maxTotalStreamlines && popSeed(st, seed)) {
        traceAndRegisterStreamline(
            st, f, cfg, seed,
            cfg.localStep, cfg.localSep, cfg.localTest, cfg.localSeedInterval
        );
    }
}
