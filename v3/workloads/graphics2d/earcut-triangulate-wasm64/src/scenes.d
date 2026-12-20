module scenes;

import earcut : Vec2, MAX_RINGS;
import ldc.intrinsics;

@nogc nothrow:

enum double PI = 3.14159265358979323846;

struct PolyScene {
    Vec2[1024] pts;
    uint[MAX_RINGS] ringStarts;
    uint[MAX_RINGS] ringCounts;
    size_t numRings;
    size_t totalVerts;
    double expectedArea;
}

private double ringSignedArea(const(Vec2)* p, size_t n) {
    double s = 0.0;
    for (size_t i = 0, j = n - 1; i < n; j = i++) {
        s += p[j].x * p[i].y - p[i].x * p[j].y;
    }
    return 0.5 * s;
}

private void pushRing(PolyScene* sc, size_t startIdx, size_t count, bool isOuter) {
    size_t r = sc.numRings++;
    sc.ringStarts[r] = cast(uint)startIdx;
    sc.ringCounts[r] = cast(uint)count;
    double a = ringSignedArea(&sc.pts[startIdx], count);
    if (a < 0.0) a = -a;
    if (isOuter) sc.expectedArea += a;
    else sc.expectedArea -= a;
}

void buildScene(PolyScene* sc, int sceneIdx) {
    sc.numRings = 0;
    sc.totalVerts = 0;
    sc.expectedArea = 0.0;

    int kind = sceneIdx % 3;
    if (kind == 0) {
        // Involute gear wheel with multi-spoked radial holes + central hex bore
        int teeth = 14 + (sceneIdx % 5) * 2;
        int outerN = teeth * 4;
        size_t s0 = sc.totalVerts;
        for (int i = 0; i < outerN; ++i) {
            int sub = i & 3;
            double ang = 2.0 * PI * cast(double)i / cast(double)outerN;
            double r = (sub == 1 || sub == 2) ? 140.0 : 114.0;
            sc.pts[sc.totalVerts++] = Vec2(160.0 + r * llvm_cos(ang), 160.0 + r * llvm_sin(ang));
        }
        pushRing(sc, s0, outerN, true);

        // Central hexagonal shaft hole
        size_t s1 = sc.totalVerts;
        for (int i = 0; i < 6; ++i) {
            double ang = 2.0 * PI * cast(double)i / 6.0;
            sc.pts[sc.totalVerts++] = Vec2(160.0 + 26.0 * llvm_cos(ang), 160.0 + 26.0 * llvm_sin(ang));
        }
        pushRing(sc, s1, 6, false);

        // 5 radial kidney/circular lightening holes
        for (int h = 0; h < 5; ++h) {
            double hAng = 2.0 * PI * cast(double)h / 5.0 + 0.15 * cast(double)sceneIdx;
            double cx = 160.0 + 68.0 * llvm_cos(hAng);
            double cy = 160.0 + 68.0 * llvm_sin(hAng);
            size_t sh = sc.totalVerts;
            for (int k = 0; k < 12; ++k) {
                double a = 2.0 * PI * cast(double)k / 12.0;
                sc.pts[sc.totalVerts++] = Vec2(cx + 16.0 * llvm_cos(a), cy + 16.0 * llvm_sin(a));
            }
            pushRing(sc, sh, 12, false);
        }
    } else if (kind == 1) {
        // Non-convex star-spiral silhouette with 4 asymmetric courtyard holes
        int ptsN = 64 + (sceneIdx & 3) * 16;
        size_t s0 = sc.totalVerts;
        for (int i = 0; i < ptsN; ++i) {
            double t = 2.0 * PI * cast(double)i / cast(double)ptsN;
            double r = 135.0 + 36.0 * llvm_sin(t * 7.0 + cast(double)sceneIdx) + 14.0 * llvm_cos(t * 13.0);
            sc.pts[sc.totalVerts++] = Vec2(160.0 + r * llvm_cos(t), 160.0 + r * llvm_sin(t));
        }
        pushRing(sc, s0, ptsN, true);

        for (int h = 0; h < 4; ++h) {
            double ang = 0.5 * PI * cast(double)h + 0.35;
            double cx = 160.0 + 48.0 * llvm_cos(ang);
            double cy = 160.0 + 48.0 * llvm_sin(ang);
            size_t sh = sc.totalVerts;
            int hn = 10;
            for (int k = 0; k < hn; ++k) {
                double a = 2.0 * PI * cast(double)k / cast(double)hn;
                double rx = ((k & 1) == 0) ? 18.0 : 11.0;
                sc.pts[sc.totalVerts++] = Vec2(cx + rx * llvm_cos(a), cy + rx * llvm_sin(a));
            }
            pushRing(sc, sh, hn, false);
        }
    } else {
        // Rectilinear architectural floorplan with L-shaped & T-shaped courtyards + collinear vertices
        size_t s0 = sc.totalVerts;
        Vec2[12] outer = [
            Vec2(10, 10), Vec2(160, 10), Vec2(310, 10), Vec2(310, 120),
            Vec2(260, 120), Vec2(260, 210), Vec2(310, 210), Vec2(310, 310),
            Vec2(180, 310), Vec2(180, 260), Vec2(10, 310), Vec2(10, 150)
        ];
        foreach (v; outer) sc.pts[sc.totalVerts++] = v;
        pushRing(sc, s0, outer.length, true);

        // Hole 1: L-shaped atrium
        size_t s1 = sc.totalVerts;
        Vec2[6] h1 = [
            Vec2(45, 45), Vec2(130, 45), Vec2(130, 85),
            Vec2(85, 85), Vec2(85, 145), Vec2(45, 145)
        ];
        foreach (v; h1) sc.pts[sc.totalVerts++] = v;
        pushRing(sc, s1, h1.length, false);

        // Hole 2: Rotated diamond stairwell
        size_t s2 = sc.totalVerts;
        double dx = 200.0 + cast(double)(sceneIdx & 3) * 4.0;
        Vec2[4] h2 = [
            Vec2(dx, 60), Vec2(dx + 35, 100), Vec2(dx, 140), Vec2(dx - 35, 100)
        ];
        foreach (v; h2) sc.pts[sc.totalVerts++] = v;
        pushRing(sc, s2, h2.length, false);

        // Hole 3: Octagonal fountain court
        size_t s3 = sc.totalVerts;
        for (int k = 0; k < 8; ++k) {
            double a = 2.0 * PI * cast(double)k / 8.0;
            sc.pts[sc.totalVerts++] = Vec2(115.0 + 28.0 * llvm_cos(a), 220.0 + 28.0 * llvm_sin(a));
        }
        pushRing(sc, s3, 8, false);
    }
}
