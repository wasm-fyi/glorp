module lot_subdivision;

import math_det;
import tensor_field;
import planar_graph;

@nogc nothrow:

enum int MAX_LOT_VERTS = 112;
enum int MAX_SUBDIV_DEPTH = 11;
enum int MAX_SUBDIV_STACK = 64;

struct LotPoly {
    int count;
    Vec2[MAX_LOT_VERTS] pts;
    ubyte[MAX_LOT_VERTS] streetEdge; // 1 = street frontage, 0 = interior cut
}

struct OBB2D {
    Vec2 center;
    Vec2 axisU; // Longest axis
    Vec2 axisV; // Orthogonal shorter axis
    double lenU;
    double lenV;
    double area;
}

struct LotSubdivItem {
    LotPoly poly;
    int depth;
}

struct LotSubdivState {
    LotSubdivItem[MAX_SUBDIV_STACK] stack;
    LotPoly tmpLeft;
    LotPoly tmpRight;
    LotPoly tmpInsetA;
    LotPoly tmpInsetB;
}

struct LotStats {
    int blockProcessed = 0;
    int lotCount = 0;
    int streetFrontageLots = 0;
    int insetClippedCount = 0;
    int insetFallbackCount = 0;
    int maxFloors = 0;
    double totalBlockArea = 0.0;
    double totalLotArea = 0.0;
    double totalFootprintArea = 0.0;
    double totalFloorArea = 0.0;
    double avgFAR = 0.0;
    ulong geometryHash = 0;
}

double polySignedAreaAndCentroid(ref const LotPoly p, out Vec2 outCentroid) pure @safe {
    if (p.count < 3) {
        outCentroid = Vec2(0.0, 0.0);
        return 0.0;
    }
    double area2 = 0.0;
    double cx = 0.0;
    double cy = 0.0;
    for (int i = 0; i < p.count; i++) {
        Vec2 a = p.pts[i];
        Vec2 b = p.pts[(i + 1) % p.count];
        double cross = a.x * b.y - b.x * a.y;
        area2 += cross;
        cx += (a.x + b.x) * cross;
        cy += (a.y + b.y) * cross;
    }
    double area = 0.5 * area2;
    if (fabsDet(area2) > 1e-10) {
        double inv = 1.0 / (3.0 * area2);
        outCentroid = Vec2(cx * inv, cy * inv);
    } else {
        outCentroid = p.pts[0];
    }
    return area;
}

bool hasStreetFrontage(ref const LotPoly p) pure @safe {
    for (int i = 0; i < p.count; i++) {
        if (p.streetEdge[i] != 0) {
            Vec2 a = p.pts[i];
            Vec2 b = p.pts[(i + 1) % p.count];
            if (vDistSq(a, b) > 9.0) { // At least 3.0 units of street frontage
                return true;
            }
        }
    }
    return false;
}

// Compute minimum-area Oriented Bounding Box (OBB) by evaluating all polygon edge orientations.
OBB2D computeOBB(ref const LotPoly p) pure @safe {
    OBB2D best;
    best.area = 1e30;
    best.axisU = Vec2(1.0, 0.0);
    best.axisV = Vec2(0.0, 1.0);
    best.lenU = 0.0;
    best.lenV = 0.0;
    best.center = Vec2(0.0, 0.0);

    if (p.count < 3) return best;

    for (int i = 0; i < p.count; i++) {
        Vec2 a = p.pts[i];
        Vec2 b = p.pts[(i + 1) % p.count];
        Vec2 edge = vSub(b, a);
        double el2 = vLenSq(edge);
        if (el2 < 1e-8) continue;

        double invL = 1.0 / sqrtDet(el2);
        Vec2 u = Vec2(edge.x * invL, edge.y * invL);
        Vec2 v = Vec2(-u.y, u.x);

        double minU = 1e30, maxU = -1e30;
        double minV = 1e30, maxV = -1e30;
        for (int k = 0; k < p.count; k++) {
            double pu = vDot(p.pts[k], u);
            double pv = vDot(p.pts[k], v);
            if (pu < minU) minU = pu;
            if (pu > maxU) maxU = pu;
            if (pv < minV) minV = pv;
            if (pv > maxV) maxV = pv;
        }

        double lu = maxU - minU;
        double lv = maxV - minV;
        double area = lu * lv;
        if (area < best.area) {
            best.area = area;
            double midU = 0.5 * (minU + maxU);
            double midV = 0.5 * (minV + maxV);
            best.center = Vec2(midU * u.x + midV * v.x, midU * u.y + midV * v.y);
            if (lu >= lv) {
                best.axisU = u;
                best.axisV = v;
                best.lenU = lu;
                best.lenV = lv;
            } else {
                best.axisU = v;
                best.axisV = Vec2(-u.x, -u.y);
                best.lenU = lv;
                best.lenV = lu;
            }
        }
    }
    return best;
}

// Exact Sutherland-Hodgman half-plane clipping keeping { q : dot(q - linePt, normal) >= 0 }.
// Preserves street-frontage edge labels accurately across every cut.
void clipPolyHalfPlane(
    ref const LotPoly src,
    Vec2 linePt,
    Vec2 normal,
    ref LotPoly dst
) pure @safe {
    dst.count = 0;
    if (src.count < 3) return;

    Vec2[MAX_LOT_VERTS] outPts;
    ubyte[MAX_LOT_VERTS] inEdgeStreet;
    int outN = 0;

    enum double EPS = 1e-9;

    for (int i = 0; i < src.count; i++) {
        Vec2 s = src.pts[i];
        Vec2 e = src.pts[(i + 1) % src.count];
        ubyte edgeIsStreet = src.streetEdge[i];

        double ds = vDot(vSub(s, linePt), normal);
        double de = vDot(vSub(e, linePt), normal);
        bool sIn = ds >= -EPS;
        bool eIn = de >= -EPS;

        if (sIn && eIn) {
            if (outN < MAX_LOT_VERTS) {
                outPts[outN] = e;
                inEdgeStreet[outN] = edgeIsStreet;
                outN++;
            }
        } else if (sIn && !eIn) {
            double denom = ds - de;
            double t = fabsDet(denom) > 1e-12 ? clampDet(ds / denom, 0.0, 1.0) : 0.0;
            if (outN < MAX_LOT_VERTS) {
                outPts[outN] = vLerp(s, e, t);
                inEdgeStreet[outN] = edgeIsStreet;
                outN++;
            }
        } else if (!sIn && eIn) {
            double denom = ds - de;
            double t = fabsDet(denom) > 1e-12 ? clampDet(ds / denom, 0.0, 1.0) : 0.0;
            if (outN < MAX_LOT_VERTS) {
                outPts[outN] = vLerp(s, e, t);
                inEdgeStreet[outN] = 0; // Interior cut line
                outN++;
            }
            if (outN < MAX_LOT_VERTS) {
                outPts[outN] = e;
                inEdgeStreet[outN] = edgeIsStreet;
                outN++;
            }
        }
    }

    if (outN < 3) {
        dst.count = 0;
        return;
    }

    // Remove degenerate coincident consecutive vertices while preserving edge flags
    int cleanN = 0;
    ubyte[MAX_LOT_VERTS] cleanInStreet;
    for (int i = 0; i < outN; i++) {
        Vec2 cur = outPts[i];
        if (cleanN > 0 && vDistSq(dst.pts[cleanN - 1], cur) < 1e-6) {
            // Keep street flag if either collapsed edge was a street
            if (inEdgeStreet[i] != 0) cleanInStreet[cleanN - 1] = 1;
            continue;
        }
        dst.pts[cleanN] = cur;
        cleanInStreet[cleanN] = inEdgeStreet[i];
        cleanN++;
    }
    if (cleanN > 2 && vDistSq(dst.pts[0], dst.pts[cleanN - 1]) < 1e-6) {
        if (cleanInStreet[cleanN - 1] != 0) cleanInStreet[0] = 1;
        cleanN--;
    }

    if (cleanN < 3) {
        dst.count = 0;
        return;
    }

    dst.count = cleanN;
    for (int i = 0; i < cleanN; i++) {
        dst.streetEdge[i] = cleanInStreet[(i + 1) % cleanN];
    }
}

// Generate an inward-setback building footprint for a parcel.
// Uses exact edge half-plane inset first; falls back to centroid scaling for strongly concave lots.
private double computeBuildingFootprint(
    ref LotSubdivState state,
    ref const LotPoly lot,
    double lotArea,
    Vec2 centroid,
    double setback,
    ref int clippedCount,
    ref int fallbackCount
) pure @safe {
    // Copy lot into tmpInsetA and clip inward against every edge
    state.tmpInsetA.count = lot.count;
    for (int i = 0; i < lot.count; i++) {
        state.tmpInsetA.pts[i] = lot.pts[i];
        state.tmpInsetA.streetEdge[i] = lot.streetEdge[i];
    }

    bool useA = true;
    bool validClip = true;

    for (int i = 0; i < lot.count; i++) {
        Vec2 a = lot.pts[i];
        Vec2 b = lot.pts[(i + 1) % lot.count];
        Vec2 edge = vSub(b, a);
        double el2 = vLenSq(edge);
        if (el2 < 1e-6) continue;
        double invL = 1.0 / sqrtDet(el2);
        // For CCW polygon, inward normal is (-dy, dx) / L
        Vec2 inwardN = Vec2(-edge.y * invL, edge.x * invL);
        // Deeper front setback on street edges, tighter side setback on interior lot lines
        double edgeSetback = lot.streetEdge[i] != 0 ? setback : (setback * 0.6);
        Vec2 shiftedPt = Vec2(a.x + inwardN.x * edgeSetback, a.y + inwardN.y * edgeSetback);

        if (useA) {
            clipPolyHalfPlane(state.tmpInsetA, shiftedPt, inwardN, state.tmpInsetB);
            if (state.tmpInsetB.count < 3) {
                validClip = false;
                break;
            }
        } else {
            clipPolyHalfPlane(state.tmpInsetB, shiftedPt, inwardN, state.tmpInsetA);
            if (state.tmpInsetA.count < 3) {
                validClip = false;
                break;
            }
        }
        useA = !useA;
    }

    if (validClip) {
        Vec2 fpCentroid;
        double fpArea = useA
            ? polySignedAreaAndCentroid(state.tmpInsetA, fpCentroid)
            : polySignedAreaAndCentroid(state.tmpInsetB, fpCentroid);
        if (fpArea >= 0.18 * lotArea && fpArea < 0.98 * lotArea) {
            clippedCount++;
            return fpArea;
        }
    }

    // Fallback: smooth centroid-relative shrink for non-convex/irregular parcels
    double scale = clampDet(1.0 - setback * 0.10, 0.58, 0.80);
    fallbackCount++;
    return lotArea * scale * scale;
}

// Try splitting `poly` along axis `cutAxis` at position `cutPt` and validate both children.
private bool trySplitLot(
    ref LotSubdivState state,
    ref const LotPoly poly,
    Vec2 cutPt,
    Vec2 cutAxis,
    double minLotArea,
    bool requireStreetAccess
) pure @safe {
    Vec2 negAxis = Vec2(-cutAxis.x, -cutAxis.y);
    clipPolyHalfPlane(poly, cutPt, negAxis, state.tmpLeft);
    clipPolyHalfPlane(poly, cutPt, cutAxis, state.tmpRight);

    if (state.tmpLeft.count < 3 || state.tmpRight.count < 3) return false;

    Vec2 cL, cR;
    double areaL = polySignedAreaAndCentroid(state.tmpLeft, cL);
    double areaR = polySignedAreaAndCentroid(state.tmpRight, cR);
    if (areaL < minLotArea || areaR < minLotArea) return false;

    if (requireStreetAccess) {
        if (!hasStreetFrontage(state.tmpLeft) || !hasStreetFrontage(state.tmpRight)) {
            return false;
        }
    }

    return true;
}

// Subdivide all extracted city blocks into building lots and compute building footprints & heights.
LotStats subdivideBlocksIntoLots(
    ref LotSubdivState state,
    ref const PlanarGraphState pg,
    ref const TensorField f,
    ref SplitMix64 rng
) pure @safe {
    LotStats stats;
    stats.geometryHash = fnv1aInit();

    for (int bi = 0; bi < pg.blockCount; bi++) {
        int bStart = pg.blockStart[bi];
        int bLen = pg.blockLen[bi];
        if (bLen < 3 || bLen > MAX_LOT_VERTS) continue;

        // Seed stack with the full city block (all perimeter edges start as street frontage)
        int sp = 0;
        state.stack[0].depth = 0;
        state.stack[0].poly.count = bLen;
        for (int k = 0; k < bLen; k++) {
            state.stack[0].poly.pts[k] = pg.blockVerts[bStart + k];
            state.stack[0].poly.streetEdge[k] = 1;
        }
        sp = 1;
        stats.blockProcessed++;
        stats.totalBlockArea += pg.blockArea[bi];

        while (sp > 0) {
            sp--;
            LotPoly cur = state.stack[sp].poly;
            int depth = state.stack[sp].depth;

            Vec2 centroid;
            double area = polySignedAreaAndCentroid(cur, centroid);
            if (area < 25.0) continue;

            OBB2D obb = computeOBB(cur);
            double dens = zoningDensity(f, centroid.x, centroid.y);

            // Zoning-driven target lot parameters
            double maxLotArea = 160.0 + (1.0 - dens) * 440.0;
            double minLotArea = 65.0 + (1.0 - dens) * 95.0;
            double minEdgeWidth = 6.5 + (1.0 - dens) * 5.0;

            bool shouldSplit = (area > maxLotArea)
                && (depth < MAX_SUBDIV_DEPTH)
                && (sp + 2 <= MAX_SUBDIV_STACK);

            bool didSplit = false;
            if (shouldSplit) {
                double jitter = rng.nextRange(-0.08, 0.08);
                // Primary attempt: cut perpendicular to longest OBB axis `axisU`
                if (obb.lenU >= 1.9 * minEdgeWidth) {
                    Vec2 cutPt = Vec2(
                        obb.center.x + jitter * obb.lenU * obb.axisU.x,
                        obb.center.y + jitter * obb.lenU * obb.axisU.y
                    );
                    if (trySplitLot(state, cur, cutPt, obb.axisU, minLotArea, true)) {
                        didSplit = true;
                    }
                }

                // Secondary attempt: cut along shorter axis `axisV` if primary would landlock a child
                if (!didSplit && obb.lenV >= 1.9 * minEdgeWidth) {
                    Vec2 cutPt = Vec2(
                        obb.center.x + jitter * obb.lenV * obb.axisV.x,
                        obb.center.y + jitter * obb.lenV * obb.axisV.y
                    );
                    if (trySplitLot(state, cur, cutPt, obb.axisV, minLotArea, true)) {
                        didSplit = true;
                    }
                }

                // Tertiary attempt for very large blocks: allow interior courtyard split along axisU
                if (!didSplit && area > 2.4 * maxLotArea && obb.lenU >= 2.2 * minEdgeWidth) {
                    Vec2 cutPt = Vec2(
                        obb.center.x + jitter * obb.lenU * obb.axisU.x,
                        obb.center.y + jitter * obb.lenU * obb.axisU.y
                    );
                    if (trySplitLot(state, cur, cutPt, obb.axisU, minLotArea, false)) {
                        didSplit = true;
                    }
                }
            }

            if (didSplit) {
                state.stack[sp].poly = state.tmpRight;
                state.stack[sp].depth = depth + 1;
                sp++;
                state.stack[sp].poly = state.tmpLeft;
                state.stack[sp].depth = depth + 1;
                sp++;
                continue;
            }

            // Emit final building lot and compute footprint + procedural building height
            stats.lotCount++;
            stats.totalLotArea += area;
            bool hasFrontage = hasStreetFrontage(cur);
            if (hasFrontage) stats.streetFrontageLots++;

            double minDim = minDet(obb.lenU, obb.lenV);
            double setback = clampDet(minDim * 0.14, 1.3, 3.2);
            double fpArea = computeBuildingFootprint(
                state, cur, area, centroid, setback,
                stats.insetClippedCount, stats.insetFallbackCount
            );
            stats.totalFootprintArea += fpArea;

            // Procedural building floor count (1..36 stories) driven by zoning density & lot scale
            double areaBoost = clampDet(sqrtDet(area) / 28.0, 0.5, 1.6);
            double heightSample = 1.0 + dens * dens * 24.0 * areaBoost + rng.nextDouble() * (2.0 + dens * 6.0);
            if (!hasFrontage) heightSample *= 0.65;
            int floors = clampInt(cast(int)(heightSample + 0.5), 1, 36);
            if (floors > stats.maxFloors) stats.maxFloors = floors;

            double floorArea = fpArea * cast(double)floors;
            stats.totalFloorArea += floorArea;

            // Deterministically hash parcel geometry & building attributes
            stats.geometryHash = fnv1aMixI32(stats.geometryHash, cur.count);
            stats.geometryHash = fnv1aMixI32(stats.geometryHash, floors);
            stats.geometryHash = fnv1aMixDouble(stats.geometryHash, centroid.x);
            stats.geometryHash = fnv1aMixDouble(stats.geometryHash, centroid.y);
            stats.geometryHash = fnv1aMixDouble(stats.geometryHash, area);
            stats.geometryHash = fnv1aMixDouble(stats.geometryHash, fpArea);
        }
    }

    if (stats.totalLotArea > 1e-6) {
        stats.avgFAR = stats.totalFloorArea / stats.totalLotArea;
    } else {
        stats.avgFAR = 0.0;
    }

    return stats;
}
