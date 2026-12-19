module block_match;

import types;

extern (C) @nogc nothrow:

// Computes squared L2 distance between two 64-element transform-domain patches
pragma(inline, true)
private float patchDist64(const float* a, const float* b) @nogc nothrow {
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (size_t i = 0; i < BLOCK_PIXELS; i += 4) {
        const float d0 = a[i + 0] - b[i + 0];
        const float d1 = a[i + 1] - b[i + 1];
        const float d2 = a[i + 2] - b[i + 2];
        const float d3 = a[i + 3] - b[i + 3];
        s0 += d0 * d0;
        s1 += d1 * d1;
        s2 += d2 * d2;
        s3 += d3 * d3;
    }
    return ((s0 + s1) + (s2 + s3)) * (1.0f / cast(float)BLOCK_PIXELS);
}

// Computes squared L2 distance between two 8x8 spatial patches directly from frame buffer
pragma(inline, true)
private float spatialPatchDist8x8(
    const float* img,
    size_t fA, size_t yA, size_t xA,
    size_t fB, size_t yB, size_t xB
) @nogc nothrow {
    float acc = 0.0f;
    for (size_t py = 0; py < BLOCK_SIZE; py++) {
        const float* rA = img + pixelIndex(fA, yA + py, xA);
        const float* rB = img + pixelIndex(fB, yB + py, xB);
        float s0 = 0.0f, s1 = 0.0f;
        for (size_t px = 0; px < BLOCK_SIZE; px += 2) {
            const float d0 = rA[px]     - rB[px];
            const float d1 = rA[px + 1] - rB[px + 1];
            s0 += d0 * d0;
            s1 += d1 * d1;
        }
        acc += s0 + s1;
    }
    return acc * (1.0f / cast(float)BLOCK_PIXELS);
}

// Maintains sorted top-maxK matches by ascending distance
private void insertMatch(
    MatchEntry* list,
    ref size_t count,
    size_t maxK,
    uint frame,
    ushort x,
    ushort y,
    float dist
) @nogc nothrow {
    if (count < maxK) {
        size_t pos = count;
        while (pos > 0 && dist < list[pos - 1].dist) {
            list[pos] = list[pos - 1];
            pos--;
        }
        list[pos] = MatchEntry(frame, x, y, dist);
        count++;
    } else if (dist < list[maxK - 1].dist) {
        size_t pos = maxK - 1;
        while (pos > 0 && dist < list[pos - 1].dist) {
            list[pos] = list[pos - 1];
            pos--;
        }
        list[pos] = MatchEntry(frame, x, y, dist);
    }
}

// Stage 1 spatio-temporal block matching in pre-thresholded 2D Haar domain.
// Returns power-of-2 group size K in {1, 2, 4, 8, 16}.
size_t matchBlocksStage1(
    VideoWorkspace* ws,
    size_t refFrame,
    size_t refY,
    size_t refX
) @nogc nothrow {
    const float* refPatch = &ws.haar2dThreshCache[patchCacheOffset(refFrame, refY, refX)];

    // Reference patch is always slot 0 with dist = 0
    ws.matches[0] = MatchEntry(cast(uint)refFrame, cast(ushort)refX, cast(ushort)refY, 0.0f);
    size_t count = 1;

    const int maxCoord = cast(int)(VideoWorkspace.PATCH_GRID - 1);

    for (size_t f = 0; f < NUM_FRAMES; f++) {
        const int radius = (f == refFrame) ? SEARCH_RADIUS_SAME : SEARCH_RADIUS_ADJ;
        int yMin = cast(int)refY - radius;
        int yMax = cast(int)refY + radius;
        int xMin = cast(int)refX - radius;
        int xMax = cast(int)refX + radius;
        if (yMin < 0) yMin = 0;
        if (xMin < 0) xMin = 0;
        if (yMax > maxCoord) yMax = maxCoord;
        if (xMax > maxCoord) xMax = maxCoord;

        for (int cy = yMin; cy <= yMax; cy += SEARCH_STRIDE) {
            for (int cx = xMin; cx <= xMax; cx += SEARCH_STRIDE) {
                if (f == refFrame && cy == cast(int)refY && cx == cast(int)refX) {
                    continue;
                }
                const float* cand = &ws.haar2dThreshCache[patchCacheOffset(f, cast(size_t)cy, cast(size_t)cx)];
                const float d = patchDist64(refPatch, cand);
                if (d < TAU_MATCH_S1) {
                    insertMatch(ws.matches.ptr, count, MAX_GROUP_S1, cast(uint)f, cast(ushort)cx, cast(ushort)cy, d);
                }
            }
        }
    }

    return floorPow2(count);
}

// Stage 2 spatio-temporal block matching directly on the clean Stage-1 Basic Estimate.
// Returns power-of-2 group size K in {1, 2, 4, 8, 16}.
size_t matchBlocksStage2(
    VideoWorkspace* ws,
    size_t refFrame,
    size_t refY,
    size_t refX
) @nogc nothrow {
    ws.matches[0] = MatchEntry(cast(uint)refFrame, cast(ushort)refX, cast(ushort)refY, 0.0f);
    size_t count = 1;

    const int maxCoord = cast(int)(VideoWorkspace.PATCH_GRID - 1);

    for (size_t f = 0; f < NUM_FRAMES; f++) {
        const int radius = (f == refFrame) ? SEARCH_RADIUS_SAME : SEARCH_RADIUS_ADJ;
        int yMin = cast(int)refY - radius;
        int yMax = cast(int)refY + radius;
        int xMin = cast(int)refX - radius;
        int xMax = cast(int)refX + radius;
        if (yMin < 0) yMin = 0;
        if (xMin < 0) xMin = 0;
        if (yMax > maxCoord) yMax = maxCoord;
        if (xMax > maxCoord) xMax = maxCoord;

        for (int cy = yMin; cy <= yMax; cy += SEARCH_STRIDE) {
            for (int cx = xMin; cx <= xMax; cx += SEARCH_STRIDE) {
                if (f == refFrame && cy == cast(int)refY && cx == cast(int)refX) {
                    continue;
                }
                const float d = spatialPatchDist8x8(
                    ws.basic.ptr,
                    refFrame, refY, refX,
                    f, cast(size_t)cy, cast(size_t)cx
                );
                if (d < TAU_MATCH_S2) {
                    insertMatch(ws.matches.ptr, count, MAX_GROUP_S2, cast(uint)f, cast(ushort)cx, cast(ushort)cy, d);
                }
            }
        }
    }

    return floorPow2(count);
}
