module bvh;

import math3d;
import scene;

@nogc nothrow:

struct BVHNode {
    AABB bounds;
    uint left;
    uint right;
    uint first;
    uint count; // > 0 means leaf
}

struct BVH {
    BVHNode* nodes;
    uint nodeCount;
    uint* triIndices;
    uint triCount;
}

private struct PrimInfo {
    AABB bounds;
    Vec3 centroid;
}

private enum int NUM_BINS = 10;

private struct SahBin {
    AABB bounds;
    uint count;
}

private uint buildRecursive(
    BVHNode* nodes,
    ref uint nodeCnt,
    uint* triIndices,
    const(PrimInfo)* prims,
    uint first,
    uint count,
    uint depth
) {
    uint idx = nodeCnt++;
    AABB bounds = AABB.empty();
    AABB cbounds = AABB.empty();
    for (uint i = 0; i < count; i++) {
        uint p = triIndices[first + i];
        bounds.expandBox(prims[p].bounds);
        cbounds.expand(prims[p].centroid);
    }
    nodes[idx].bounds = bounds;
    nodes[idx].left = 0;
    nodes[idx].right = 0;
    nodes[idx].first = first;

    if (count <= 4 || depth >= 48) {
        nodes[idx].count = count;
        return idx;
    }

    float parentArea = bounds.surfaceArea();
    if (parentArea < 1e-10f) {
        nodes[idx].count = count;
        return idx;
    }

    float bestCost = 1e30f;
    int bestAxis = -1;
    int bestSplit = -1;

    for (int axis = 0; axis < 3; axis++) {
        float cmin = (axis == 0) ? cbounds.bmin.x : (axis == 1 ? cbounds.bmin.y : cbounds.bmin.z);
        float cmax = (axis == 0) ? cbounds.bmax.x : (axis == 1 ? cbounds.bmax.y : cbounds.bmax.z);
        float extent = cmax - cmin;
        if (extent < 1e-6f) continue;

        SahBin[NUM_BINS] bins;
        for (int b = 0; b < NUM_BINS; b++) {
            bins[b].bounds = AABB.empty();
            bins[b].count = 0;
        }

        float scale = cast(float)NUM_BINS / extent;
        for (uint i = 0; i < count; i++) {
            uint p = triIndices[first + i];
            float c = (axis == 0) ? prims[p].centroid.x : (axis == 1 ? prims[p].centroid.y : prims[p].centroid.z);
            int b = cast(int)((c - cmin) * scale);
            if (b < 0) b = 0;
            if (b >= NUM_BINS) b = NUM_BINS - 1;
            bins[b].count++;
            bins[b].bounds.expandBox(prims[p].bounds);
        }

        float[NUM_BINS - 1] leftArea;
        uint[NUM_BINS - 1] leftCount;
        AABB accL = AABB.empty();
        uint cntL = 0;
        for (int b = 0; b < NUM_BINS - 1; b++) {
            accL.expandBox(bins[b].bounds);
            cntL += bins[b].count;
            leftArea[b] = accL.surfaceArea();
            leftCount[b] = cntL;
        }

        AABB accR = AABB.empty();
        uint cntR = 0;
        for (int b = NUM_BINS - 1; b >= 1; b--) {
            accR.expandBox(bins[b].bounds);
            cntR += bins[b].count;
            uint lc = leftCount[b - 1];
            if (lc == 0 || cntR == 0) continue;
            float cost = 1.0f + (leftArea[b - 1] * cast(float)lc + accR.surfaceArea() * cast(float)cntR) / parentArea;
            if (cost < bestCost) {
                bestCost = cost;
                bestAxis = axis;
                bestSplit = b;
            }
        }
    }

    if (bestAxis < 0) {
        nodes[idx].count = count;
        return idx;
    }

    float cmin = (bestAxis == 0) ? cbounds.bmin.x : (bestAxis == 1 ? cbounds.bmin.y : cbounds.bmin.z);
    float cmax = (bestAxis == 0) ? cbounds.bmax.x : (bestAxis == 1 ? cbounds.bmax.y : cbounds.bmax.z);
    float scale = cast(float)NUM_BINS / (cmax - cmin);

    uint i = first;
    uint j = first + count;
    while (i < j) {
        uint p = triIndices[i];
        float c = (bestAxis == 0) ? prims[p].centroid.x : (bestAxis == 1 ? prims[p].centroid.y : prims[p].centroid.z);
        int b = cast(int)((c - cmin) * scale);
        if (b < 0) b = 0;
        if (b >= NUM_BINS) b = NUM_BINS - 1;
        if (b < bestSplit) {
            i++;
        } else {
            j--;
            uint tmp = triIndices[i];
            triIndices[i] = triIndices[j];
            triIndices[j] = tmp;
        }
    }

    uint leftCnt = i - first;
    if (leftCnt == 0 || leftCnt == count) {
        leftCnt = count / 2;
    }

    nodes[idx].count = 0;
    nodes[idx].left = buildRecursive(nodes, nodeCnt, triIndices, prims, first, leftCnt, depth + 1);
    nodes[idx].right = buildRecursive(nodes, nodeCnt, triIndices, prims, first + leftCnt, count - leftCnt, depth + 1);
    return idx;
}

BVH buildBvh(const ref Scene sc) {
    uint n = sc.triCount;
    uint* triIndices = cast(uint*)glorp_malloc(uint.sizeof * n);
    PrimInfo* prims = cast(PrimInfo*)glorp_malloc(PrimInfo.sizeof * n);

    for (uint i = 0; i < n; i++) {
        triIndices[i] = i;
        Triangle t = sc.tris[i];
        AABB b = AABB.empty();
        b.expand(t.v0);
        b.expand(t.v0 + t.e1);
        b.expand(t.v0 + t.e2);
        prims[i].bounds = b;
        prims[i].centroid = (t.v0 + (t.v0 + t.e1) + (t.v0 + t.e2)) * (1.0f / 3.0f);
    }

    BVHNode* nodes = cast(BVHNode*)glorp_malloc(BVHNode.sizeof * (2 * n + 4));
    uint nodeCnt = 0;
    buildRecursive(nodes, nodeCnt, triIndices, prims, 0, n, 0);
    glorp_free(prims);

    return BVH(nodes, nodeCnt, triIndices, n);
}
