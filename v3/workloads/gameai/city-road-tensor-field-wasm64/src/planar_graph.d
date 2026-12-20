module planar_graph;

import math_det;
import tensor_field;
import streamline;

@nogc nothrow:

enum int MAX_RAW_SEGS = 65536;
enum int PG_GRID_N = 96;
enum int PG_GRID_CELLS = PG_GRID_N * PG_GRID_N;
enum int MAX_PG_ENTRIES = 262144;
enum int MAX_SPLITS = 262144;

enum int MAX_VERTS = 65536;
enum int V_GRID_N = 160;
enum int V_GRID_CELLS = V_GRID_N * V_GRID_N;

enum int MAX_EDGES = 131072;
enum int MAX_HALF_EDGES = MAX_EDGES * 2;

enum int MAX_BLOCKS = 8192;
enum int MAX_BLOCK_VERTS_POOL = 131072;
enum int MAX_FACE_RING = 1024;
enum int MAX_SIMPLIFIED_BLOCK_VERTS = 96;

struct RawSegment {
    Vec2 a;
    Vec2 b;
    int lineId;
    int segInLine;
    ubyte hierarchy;
}

struct PlanarEdge {
    int u;
    int v;
    ubyte hierarchy;
    bool active;
}

struct HalfEdge {
    int origin;
    int dest;
    int twin;
    int next;
    int outNext;
    bool visited;
}

struct PlanarStats {
    int rawSegCount = 0;
    int snappedEndpoints = 0;
    int intersectionCount = 0;
    int totalVerts = 0;
    int totalEdges = 0;
    int activeVerts = 0;
    int activeEdges = 0;
    int prunedStubEdges = 0;
    int components = 0;
    int rawFaceCount = 0;
    int blockCount = 0;
    double totalBlockArea = 0.0;
    bool eulerValid = false;
}

struct PlanarGraphState {
    // Raw street segments
    int rawSegCount;
    RawSegment[MAX_RAW_SEGS] rawSegs;

    // Spatial hash grid for raw segments
    int pgEntryCount;
    int[PG_GRID_CELLS] pgHead;
    int[MAX_PG_ENTRIES] pgSegId;
    int[MAX_PG_ENTRIES] pgNext;
    int[MAX_RAW_SEGS] visitedStamp;

    // Per-segment split parameter lists
    int splitCount;
    int[MAX_RAW_SEGS] segSplitHead;
    double[MAX_SPLITS] splitT;
    int[MAX_SPLITS] splitNext;

    // Planar vertices + welding grid
    int vertCount;
    Vec2[MAX_VERTS] vertPos;
    int[V_GRID_CELLS] vGridHead;
    int[MAX_VERTS] vGridNext;

    // Undirected edges + adjacency lists for deduplication & BFS/pruning
    int edgeCount;
    PlanarEdge[MAX_EDGES] edges;
    int[MAX_VERTS] adjHead;
    int[MAX_HALF_EDGES] adjEdge;
    int[MAX_HALF_EDGES] adjTo;
    int[MAX_HALF_EDGES] adjNext;
    int adjCount;

    // Pruning & BFS scratch
    int[MAX_VERTS] vertDeg;
    int[MAX_VERTS] queue;
    ubyte[MAX_VERTS] compVisited;

    // DCEL half-edges
    int halfEdgeCount;
    HalfEdge[MAX_HALF_EDGES] halfEdges;
    int[MAX_VERTS] outHead;

    // Extracted valid city block polygons (flat vertex pool)
    int blockCount;
    int blockVertPoolCount;
    Vec2[MAX_BLOCK_VERTS_POOL] blockVerts;
    int[MAX_BLOCKS] blockStart;
    int[MAX_BLOCKS] blockLen;
    double[MAX_BLOCKS] blockArea;

    // Scratch ring for face walking
    Vec2[MAX_FACE_RING] faceRing;
    Vec2[MAX_FACE_RING] faceSimp;
}

private void resetSegGrid(ref PlanarGraphState pg) pure @trusted {
    pg.pgEntryCount = 0;
    for (int i = 0; i < PG_GRID_CELLS; i++) {
        pg.pgHead[i] = -1;
    }
}

private void insertSegIntoGrid(
    ref PlanarGraphState pg, ref const TensorField f,
    int segIdx, double pad
) pure @safe {
    auto s = pg.rawSegs[segIdx];
    double minX = minDet(s.a.x, s.b.x) - pad;
    double maxX = maxDet(s.a.x, s.b.x) + pad;
    double minY = minDet(s.a.y, s.b.y) - pad;
    double maxY = maxDet(s.a.y, s.b.y) + pad;

    int gx0 = clampInt(cast(int)((minX / f.width) * PG_GRID_N), 0, PG_GRID_N - 1);
    int gx1 = clampInt(cast(int)((maxX / f.width) * PG_GRID_N), 0, PG_GRID_N - 1);
    int gy0 = clampInt(cast(int)((minY / f.height) * PG_GRID_N), 0, PG_GRID_N - 1);
    int gy1 = clampInt(cast(int)((maxY / f.height) * PG_GRID_N), 0, PG_GRID_N - 1);

    for (int gy = gy0; gy <= gy1; gy++) {
        int row = gy * PG_GRID_N;
        for (int gx = gx0; gx <= gx1; gx++) {
            if (pg.pgEntryCount >= MAX_PG_ENTRIES) return;
            int e = pg.pgEntryCount++;
            int cell = row + gx;
            pg.pgSegId[e] = segIdx;
            pg.pgNext[e] = pg.pgHead[cell];
            pg.pgHead[cell] = e;
        }
    }
}

private void addRawSeg(
    ref PlanarGraphState pg, Vec2 a, Vec2 b, int lineId, int segInLine, ubyte hierarchy
) pure @safe {
    if (pg.rawSegCount >= MAX_RAW_SEGS) return;
    if (vDistSq(a, b) < 1e-6) return;
    pg.rawSegs[pg.rawSegCount++] = RawSegment(a, b, lineId, segInLine, hierarchy);
}

private void addSplitParam(ref PlanarGraphState pg, int segIdx, double t) pure @safe {
    if (t <= 1e-5 || t >= 1.0 - 1e-5) return;
    if (pg.splitCount >= MAX_SPLITS) return;
    int id = pg.splitCount++;
    pg.splitT[id] = t;
    pg.splitNext[id] = pg.segSplitHead[segIdx];
    pg.segSplitHead[segIdx] = id;
}

private int findOrAddVertex(
    ref PlanarGraphState pg, ref const TensorField f,
    Vec2 pos, double weldRadius
) pure @safe {
    double weldSq = weldRadius * weldRadius;
    int gx = clampInt(cast(int)((pos.x / f.width) * V_GRID_N), 0, V_GRID_N - 1);
    int gy = clampInt(cast(int)((pos.y / f.height) * V_GRID_N), 0, V_GRID_N - 1);

    int x0 = maxInt(0, gx - 1);
    int x1 = minInt(V_GRID_N - 1, gx + 1);
    int y0 = maxInt(0, gy - 1);
    int y1 = minInt(V_GRID_N - 1, gy + 1);

    int bestId = -1;
    double bestD2 = weldSq;

    for (int cy = y0; cy <= y1; cy++) {
        int row = cy * V_GRID_N;
        for (int cx = x0; cx <= x1; cx++) {
            int vid = pg.vGridHead[row + cx];
            while (vid >= 0) {
                double d2 = vDistSq(pg.vertPos[vid], pos);
                if (d2 < bestD2) {
                    bestD2 = d2;
                    bestId = vid;
                }
                vid = pg.vGridNext[vid];
            }
        }
    }

    if (bestId >= 0) return bestId;
    if (pg.vertCount >= MAX_VERTS) return -1;

    int id = pg.vertCount++;
    pg.vertPos[id] = pos;
    int cell = gy * V_GRID_N + gx;
    pg.vGridNext[id] = pg.vGridHead[cell];
    pg.vGridHead[cell] = id;
    pg.adjHead[id] = -1;
    pg.vertDeg[id] = 0;
    return id;
}

private bool addUndirectedEdge(ref PlanarGraphState pg, int u, int v, ubyte hierarchy) pure @safe {
    if (u < 0 || v < 0 || u == v) return false;
    // Deduplicate parallel edges via u's adjacency list
    int cur = pg.adjHead[u];
    while (cur >= 0) {
        if (pg.adjTo[cur] == v) {
            return false;
        }
        cur = pg.adjNext[cur];
    }
    if (pg.edgeCount >= MAX_EDGES || pg.adjCount + 2 > MAX_HALF_EDGES) return false;

    int eid = pg.edgeCount++;
    pg.edges[eid] = PlanarEdge(u, v, hierarchy, true);

    int a0 = pg.adjCount++;
    pg.adjEdge[a0] = eid;
    pg.adjTo[a0] = v;
    pg.adjNext[a0] = pg.adjHead[u];
    pg.adjHead[u] = a0;

    int a1 = pg.adjCount++;
    pg.adjEdge[a1] = eid;
    pg.adjTo[a1] = u;
    pg.adjNext[a1] = pg.adjHead[v];
    pg.adjHead[v] = a1;

    pg.vertDeg[u]++;
    pg.vertDeg[v]++;
    return true;
}

private bool isOnDomainBoundary(ref const TensorField f, Vec2 p, double eps) pure @safe {
    return fabsDet(p.x - f.margin) < eps
        || fabsDet(p.x - (f.width - f.margin)) < eps
        || fabsDet(p.y - f.margin) < eps
        || fabsDet(p.y - (f.height - f.margin)) < eps;
}

// Try snapping an open streamline endpoint onto the closest non-same-line segment within snapRadius.
private bool trySnapEndpoint(
    ref PlanarGraphState pg, ref const TensorField f,
    Vec2 endpoint, int lineId, ubyte hierarchy, double snapRadius
) pure @safe {
    if (isOnDomainBoundary(f, endpoint, 1.5)) return false;

    double bestD2 = snapRadius * snapRadius;
    Vec2 bestProj = endpoint;
    bool found = false;

    int gx = clampInt(cast(int)((endpoint.x / f.width) * PG_GRID_N), 0, PG_GRID_N - 1);
    int gy = clampInt(cast(int)((endpoint.y / f.height) * PG_GRID_N), 0, PG_GRID_N - 1);
    int rad = cast(int)((snapRadius / (f.width / PG_GRID_N))) + 1;

    int x0 = maxInt(0, gx - rad);
    int x1 = minInt(PG_GRID_N - 1, gx + rad);
    int y0 = maxInt(0, gy - rad);
    int y1 = minInt(PG_GRID_N - 1, gy + rad);

    for (int cy = y0; cy <= y1; cy++) {
        int row = cy * PG_GRID_N;
        for (int cx = x0; cx <= x1; cx++) {
            int entry = pg.pgHead[row + cx];
            while (entry >= 0) {
                int sid = pg.pgSegId[entry];
                auto s = pg.rawSegs[sid];
                if (s.lineId != lineId) {
                    double t;
                    double d2 = pointToSegmentDistSq(endpoint, s.a, s.b, t);
                    if (d2 < bestD2) {
                        bestD2 = d2;
                        bestProj = vLerp(s.a, s.b, t);
                        found = true;
                    }
                }
                entry = pg.pgNext[entry];
            }
        }
    }

    if (found && bestD2 > 0.04) {
        // Extend slightly past bestProj so Stage B's exact intersection test hits cleanly
        Vec2 dir = vNorm(vSub(bestProj, endpoint));
        Vec2 target = Vec2(bestProj.x + 0.15 * dir.x, bestProj.y + 0.15 * dir.y);
        addRawSeg(pg, endpoint, target, lineId, -100, hierarchy);
        return true;
    }
    return false;
}

// Simplify a closed ring by removing nearly-collinear redundant polyline vertices.
private int simplifyClosedRing(const(Vec2)* src, int n, Vec2* dst, double colinearEps) pure @trusted {
    if (n <= 3) {
        for (int i = 0; i < n; i++) dst[i] = src[i];
        return n;
    }

    int outN = 0;
    for (int i = 0; i < n; i++) {
        Vec2 prev = src[(i - 1 + n) % n];
        Vec2 cur = src[i];
        Vec2 next = src[(i + 1) % n];
        Vec2 d1 = vSub(cur, prev);
        Vec2 d2 = vSub(next, cur);
        double l1 = vLen(d1);
        double l2 = vLen(d2);
        if (l1 < 0.25 || l2 < 0.25) continue;
        double crossNorm = fabsDet(vCross(d1, d2)) / (l1 * l2);
        double dotVal = vDot(d1, d2);
        // Keep vertex if it turns meaningfully or if keeping avoids dropping below triangle
        if (crossNorm > colinearEps || dotVal < 0.0) {
            dst[outN++] = cur;
        }
    }

    if (outN < 3) {
        int m = minInt(n, MAX_SIMPLIFIED_BLOCK_VERTS);
        for (int i = 0; i < m; i++) dst[i] = src[i];
        return m;
    }
    return outN;
}

// Build complete Planar Straight-Line Graph (PSLG) from streamlines,
// prune degree-1 dangling stubs, construct DCEL half-edges, and extract city block polygons.
PlanarStats buildPlanarGraphAndBlocks(
    ref PlanarGraphState pg,
    ref const StreamlineState sl,
    ref const TensorField f,
    double snapRadius,
    double minBlockArea,
    double maxBlockArea
) pure @trusted {
    PlanarStats stats;
    pg.rawSegCount = 0;
    pg.splitCount = 0;
    pg.vertCount = 0;
    pg.edgeCount = 0;
    pg.adjCount = 0;
    pg.halfEdgeCount = 0;
    pg.blockCount = 0;
    pg.blockVertPoolCount = 0;

    // 1. Collect raw segments from all streamlines
    for (int li = 0; li < sl.slCount; li++) {
        auto info = sl.lines[li];
        for (int k = 0; k < info.pointCount - 1; k++) {
            Vec2 a = sl.points[info.pointStart + k];
            Vec2 b = sl.points[info.pointStart + k + 1];
            addRawSeg(pg, a, b, li, k, info.hierarchy);
        }
    }

    // Add outer perimeter boulevard framing the city domain [margin, w-margin] x [margin, h-margin]
    {
        double x0 = f.margin;
        double x1 = f.width - f.margin;
        double y0 = f.margin;
        double y1 = f.height - f.margin;
        int divN = 24;
        for (int k = 0; k < divN; k++) {
            double t0 = cast(double)k / cast(double)divN;
            double t1 = cast(double)(k + 1) / cast(double)divN;
            addRawSeg(pg, Vec2(x0 + (x1 - x0) * t0, y0), Vec2(x0 + (x1 - x0) * t1, y0), -1, k, 0);
            addRawSeg(pg, Vec2(x1, y0 + (y1 - y0) * t0), Vec2(x1, y0 + (y1 - y0) * t1), -2, k, 0);
            addRawSeg(pg, Vec2(x1 - (x1 - x0) * t0, y1), Vec2(x1 - (x1 - x0) * t1, y1), -3, k, 0);
            addRawSeg(pg, Vec2(x0, y1 - (y1 - y0) * t0), Vec2(x0, y1 - (y1 - y0) * t1), -4, k, 0);
        }
    }

    // 2. Stage A: Snap open streamline endpoints to nearby segments to close T-junctions
    resetSegGrid(pg);
    int initialSegCount = pg.rawSegCount;
    for (int i = 0; i < initialSegCount; i++) {
        insertSegIntoGrid(pg, f, i, snapRadius);
    }
    for (int li = 0; li < sl.slCount; li++) {
        auto info = sl.lines[li];
        if (info.pointCount < 2) continue;
        Vec2 pStart = sl.points[info.pointStart];
        Vec2 pEnd = sl.points[info.pointStart + info.pointCount - 1];
        if (trySnapEndpoint(pg, f, pStart, li, info.hierarchy, snapRadius)) {
            stats.snappedEndpoints++;
        }
        if (trySnapEndpoint(pg, f, pEnd, li, info.hierarchy, snapRadius)) {
            stats.snappedEndpoints++;
        }
    }

    stats.rawSegCount = pg.rawSegCount;

    // 3. Stage B: Exact pairwise segment-segment intersection via spatial grid
    resetSegGrid(pg);
    for (int i = 0; i < pg.rawSegCount; i++) {
        pg.segSplitHead[i] = -1;
        pg.visitedStamp[i] = -1;
        insertSegIntoGrid(pg, f, i, 0.5);
    }

    for (int i = 0; i < pg.rawSegCount; i++) {
        auto si = pg.rawSegs[i];
        double minX = minDet(si.a.x, si.b.x) - 0.5;
        double maxX = maxDet(si.a.x, si.b.x) + 0.5;
        double minY = minDet(si.a.y, si.b.y) - 0.5;
        double maxY = maxDet(si.a.y, si.b.y) + 0.5;

        int gx0 = clampInt(cast(int)((minX / f.width) * PG_GRID_N), 0, PG_GRID_N - 1);
        int gx1 = clampInt(cast(int)((maxX / f.width) * PG_GRID_N), 0, PG_GRID_N - 1);
        int gy0 = clampInt(cast(int)((minY / f.height) * PG_GRID_N), 0, PG_GRID_N - 1);
        int gy1 = clampInt(cast(int)((maxY / f.height) * PG_GRID_N), 0, PG_GRID_N - 1);

        for (int gy = gy0; gy <= gy1; gy++) {
            int row = gy * PG_GRID_N;
            for (int gx = gx0; gx <= gx1; gx++) {
                int entry = pg.pgHead[row + gx];
                while (entry >= 0) {
                    int j = pg.pgSegId[entry];
                    if (j > i && pg.visitedStamp[j] != i) {
                        pg.visitedStamp[j] = i;
                        auto sj = pg.rawSegs[j];

                        // Skip adjacent consecutive segments along the same streamline
                        bool sameConsec = (si.lineId == sj.lineId)
                            && (si.segInLine >= 0 && sj.segInLine >= 0)
                            && (si.segInLine - sj.segInLine <= 1)
                            && (sj.segInLine - si.segInLine <= 1);

                        if (!sameConsec) {
                            double t, u;
                            Vec2 pt;
                            if (segmentIntersect(si.a, si.b, sj.a, sj.b, t, u, pt)) {
                                stats.intersectionCount++;
                                addSplitParam(pg, i, t);
                                addSplitParam(pg, j, u);
                            }
                        }
                    }
                    entry = pg.pgNext[entry];
                }
            }
        }
    }

    // 4. Stage C: Split raw segments at sorted intersection params & weld vertices
    for (int i = 0; i < V_GRID_CELLS; i++) {
        pg.vGridHead[i] = -1;
    }

    enum double WELD_RADIUS = 0.05;
    double[128] params;

    for (int i = 0; i < pg.rawSegCount; i++) {
        int nP = 0;
        params[nP++] = 0.0;
        params[nP++] = 1.0;

        int sp = pg.segSplitHead[i];
        while (sp >= 0 && nP < 128) {
            params[nP++] = pg.splitT[sp];
            sp = pg.splitNext[sp];
        }

        // Insertion sort split parameters
        for (int a = 1; a < nP; a++) {
            double key = params[a];
            int b = a - 1;
            while (b >= 0 && params[b] > key) {
                params[b + 1] = params[b];
                b--;
            }
            params[b + 1] = key;
        }

        auto s = pg.rawSegs[i];
        double prevT = params[0];
        for (int k = 1; k < nP; k++) {
            double curT = params[k];
            if (curT - prevT < 1e-4) continue;
            Vec2 p0 = vLerp(s.a, s.b, prevT);
            Vec2 p1 = vLerp(s.a, s.b, curT);
            int u = findOrAddVertex(pg, f, p0, WELD_RADIUS);
            int v = findOrAddVertex(pg, f, p1, WELD_RADIUS);
            addUndirectedEdge(pg, u, v, s.hierarchy);
            prevT = curT;
        }
    }

    stats.totalVerts = pg.vertCount;
    stats.totalEdges = pg.edgeCount;

    // 5. Stage D: Iteratively prune degree-1 dangling stubs
    int qHead = 0;
    int qTail = 0;
    for (int v = 0; v < pg.vertCount; v++) {
        if (pg.vertDeg[v] == 1) {
            pg.queue[qTail++] = v;
        }
    }

    while (qHead < qTail) {
        int v = pg.queue[qHead++];
        if (pg.vertDeg[v] != 1) continue;
        int cur = pg.adjHead[v];
        while (cur >= 0) {
            int eid = pg.adjEdge[cur];
            if (pg.edges[eid].active) {
                pg.edges[eid].active = false;
                stats.prunedStubEdges++;
                int w = pg.adjTo[cur];
                pg.vertDeg[v]--;
                pg.vertDeg[w]--;
                if (pg.vertDeg[w] == 1) {
                    pg.queue[qTail++] = w;
                }
                break;
            }
            cur = pg.adjNext[cur];
        }
    }

    // Count active vertices, active edges, and connected components
    for (int v = 0; v < pg.vertCount; v++) {
        pg.outHead[v] = -1;
        pg.compVisited[v] = 0;
        if (pg.vertDeg[v] > 0) stats.activeVerts++;
    }
    for (int e = 0; e < pg.edgeCount; e++) {
        if (pg.edges[e].active) stats.activeEdges++;
    }

    for (int v = 0; v < pg.vertCount; v++) {
        if (pg.vertDeg[v] <= 0 || pg.compVisited[v]) continue;
        stats.components++;
        int bh = 0, bt = 0;
        pg.compVisited[v] = 1;
        pg.queue[bt++] = v;
        while (bh < bt) {
            int curV = pg.queue[bh++];
            int adj = pg.adjHead[curV];
            while (adj >= 0) {
                int eid = pg.adjEdge[adj];
                if (pg.edges[eid].active) {
                    int nb = pg.adjTo[adj];
                    if (!pg.compVisited[nb]) {
                        pg.compVisited[nb] = 1;
                        pg.queue[bt++] = nb;
                    }
                }
                adj = pg.adjNext[adj];
            }
        }
    }

    // 6. Stage E: Build DCEL half-edges for all active edges
    for (int e = 0; e < pg.edgeCount; e++) {
        if (!pg.edges[e].active) continue;
        if (pg.halfEdgeCount + 2 > MAX_HALF_EDGES) break;

        int u = pg.edges[e].u;
        int v = pg.edges[e].v;
        int h0 = pg.halfEdgeCount++;
        int h1 = pg.halfEdgeCount++;

        pg.halfEdges[h0] = HalfEdge(u, v, h1, -1, pg.outHead[u], false);
        pg.outHead[u] = h0;

        pg.halfEdges[h1] = HalfEdge(v, u, h0, -1, pg.outHead[v], false);
        pg.outHead[v] = h1;
    }

    // Sort outgoing half-edges CCW by angle at every vertex & wire DCEL `next` pointers
    int[64] outList;
    double[64] outAng;
    for (int v = 0; v < pg.vertCount; v++) {
        int deg = 0;
        int h = pg.outHead[v];
        while (h >= 0 && deg < 64) {
            int dst = pg.halfEdges[h].dest;
            outList[deg] = h;
            outAng[deg] = atan2Det(
                pg.vertPos[dst].y - pg.vertPos[v].y,
                pg.vertPos[dst].x - pg.vertPos[v].x
            );
            deg++;
            h = pg.halfEdges[h].outNext;
        }
        if (deg == 0) continue;

        // Insertion sort by angle ascending (CCW)
        for (int a = 1; a < deg; a++) {
            int keyH = outList[a];
            double keyA = outAng[a];
            int b = a - 1;
            while (b >= 0 && outAng[b] > keyA) {
                outList[b + 1] = outList[b];
                outAng[b + 1] = outAng[b];
                b--;
            }
            outList[b + 1] = keyH;
            outAng[b + 1] = keyA;
        }

        // For incoming half-edge hIn = twin(outList[k]), its left-face successor
        // is the outgoing half-edge immediately clockwise from outList[k].
        for (int k = 0; k < deg; k++) {
            int hIn = pg.halfEdges[outList[k]].twin;
            int prevIdx = (k == 0) ? (deg - 1) : (k - 1);
            pg.halfEdges[hIn].next = outList[prevIdx];
        }
    }

    // Walk all minimal half-edge cycles to extract closed city blocks
    for (int hStart = 0; hStart < pg.halfEdgeCount; hStart++) {
        if (pg.halfEdges[hStart].visited) continue;

        int cur = hStart;
        int ringLen = 0;
        bool closedCleanly = false;
        int steps = 0;

        while (cur >= 0 && steps < MAX_FACE_RING * 4) {
            if (pg.halfEdges[cur].visited) {
                closedCleanly = (cur == hStart);
                break;
            }
            pg.halfEdges[cur].visited = true;
            if (ringLen < MAX_FACE_RING) {
                pg.faceRing[ringLen++] = pg.vertPos[pg.halfEdges[cur].origin];
            }
            cur = pg.halfEdges[cur].next;
            steps++;
        }

        if (!closedCleanly || ringLen < 3) continue;
        stats.rawFaceCount++;

        // Compute signed area & centroid via shoelace formula
        double area2 = 0.0;
        double cxAcc = 0.0;
        double cyAcc = 0.0;
        for (int i = 0; i < ringLen; i++) {
            Vec2 p = pg.faceRing[i];
            Vec2 q = pg.faceRing[(i + 1) % ringLen];
            double cross = p.x * q.y - q.x * p.y;
            area2 += cross;
            cxAcc += (p.x + q.x) * cross;
            cyAcc += (p.y + q.y) * cross;
        }
        double area = 0.5 * area2;

        // Positive area = bounded CCW interior face; negative = unbounded CW outer face
        if (area < minBlockArea || area > maxBlockArea) continue;

        double inv3A2 = 1.0 / (3.0 * area2);
        Vec2 centroid = Vec2(cxAcc * inv3A2, cyAcc * inv3A2);

        // Exclude faces centered inside the river channel
        if (isInRiver(f, centroid.x, centroid.y)) continue;

        // Simplify redundant near-collinear polyline vertices along curved roads
        int simpLen = simplifyClosedRing(pg.faceRing.ptr, ringLen, pg.faceSimp.ptr, 0.025);
        if (simpLen > MAX_SIMPLIFIED_BLOCK_VERTS) {
            simpLen = simplifyClosedRing(pg.faceRing.ptr, ringLen, pg.faceSimp.ptr, 0.08);
        }
        if (simpLen < 3 || simpLen > MAX_SIMPLIFIED_BLOCK_VERTS) continue;

        // Recompute area of simplified polygon to verify validity
        double simpArea2 = 0.0;
        for (int i = 0; i < simpLen; i++) {
            Vec2 p = pg.faceSimp[i];
            Vec2 q = pg.faceSimp[(i + 1) % simpLen];
            simpArea2 += p.x * q.y - q.x * p.y;
        }
        double simpArea = 0.5 * simpArea2;
        if (simpArea < minBlockArea) continue;

        if (pg.blockCount >= MAX_BLOCKS) continue;
        if (pg.blockVertPoolCount + simpLen > MAX_BLOCK_VERTS_POOL) continue;

        int bi = pg.blockCount++;
        pg.blockStart[bi] = pg.blockVertPoolCount;
        pg.blockLen[bi] = simpLen;
        pg.blockArea[bi] = simpArea;
        for (int i = 0; i < simpLen; i++) {
            pg.blockVerts[pg.blockVertPoolCount++] = pg.faceSimp[i];
        }
        stats.blockCount++;
        stats.totalBlockArea += simpArea;
    }

    // Verify Euler topological characteristic for a planar embedding:
    // Each connected component has its own outer face in the half-edge cycle decomposition,
    // so V - E + F_raw == 2 * C for an exact planar graph.
    stats.eulerValid = (stats.activeVerts - stats.activeEdges + stats.rawFaceCount) == (2 * stats.components);

    return stats;
}
