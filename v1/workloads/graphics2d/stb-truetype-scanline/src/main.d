module main;

import truetype;
import rasterizer;
import glyphs;

extern(C) @nogc nothrow:

enum uint MAX_POINTS = 2048;
enum uint MAX_CONTOURS = 16;
enum uint MAX_EDGES = 2048;
enum uint MAX_BITMAP = 80 * 80;

__gshared PointF[MAX_POINTS] g_points;
__gshared uint[MAX_CONTOURS] g_contourLens;
__gshared Edge[MAX_EDGES] g_edges;
__gshared ubyte[MAX_BITMAP] g_bitmap;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong fnv1a64_bytes(ulong h, const ubyte* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

ulong benchmark() {
    ulong checksum = 0xcbf29ce484222325UL;

    static immutable float[4] scales = [0.018f, 0.028f, 0.042f, 0.064f];
    static immutable float[4] subShifts = [0.0f, 0.25f, 0.5f, 0.75f];

    // Golden verification on glyph 'O' at 48px: center hole must be 0, ring interior must be 255
    {
        auto gO = GLYPH_BANK[4];
        float scale = 0.048f;
        uint numContours;
        uint nPts = flattenCurves(
            gO.verts, gO.numVerts, 0.35f / scale,
            g_points.ptr, MAX_POINTS, g_contourLens.ptr, MAX_CONTOURS, numContours
        );
        uint nEdges = buildEdgesFromContours(
            g_points.ptr, g_contourLens.ptr, numContours,
            scale, scale, 0.0f, 0.0f, false, g_edges.ptr, MAX_EDGES
        );
        int w = 52;
        int h = 52;
        rasterizeGlyphEdges(g_bitmap.ptr, w, h, 0, 0, g_edges.ptr, nEdges);
        // Center of 'O' (24, 24) is inside inner hole -> coverage 0
        if (g_bitmap[24 * w + 24] != 0) return 0xDEAD0001UL;
        // Left stroke of 'O' (x=9, y=24) -> full coverage 255
        if (g_bitmap[24 * w + 9] != 255) return 0xDEAD0002UL;
        // Verify anti-aliased edge pixels exist (0 < alpha < 255)
        uint aaCount = 0;
        for (int i = 0; i < w * h; i++) {
            if (g_bitmap[i] > 0 && g_bitmap[i] < 255) aaCount++;
        }
        if (aaCount < 20) return 0xDEAD0003UL;
    }

    for (uint sIdx = 0; sIdx < 4; sIdx++) {
        float scale = scales[sIdx];
        float flatness = 0.35f / scale;

        for (uint gIdx = 0; gIdx < 5; gIdx++) {
            GlyphSpec gs = GLYPH_BANK[gIdx];
            uint numContours;
            uint nPts = flattenCurves(
                gs.verts, gs.numVerts, flatness,
                g_points.ptr, MAX_POINTS, g_contourLens.ptr, MAX_CONTOURS, numContours
            );
            if (nPts == 0) return 0xDEAD0004UL;

            for (uint shIdx = 0; shIdx < 4; shIdx++) {
                float sx = subShifts[shIdx];
                float sy = subShifts[(shIdx + 1) & 3];

                int x0 = cast(int)(gs.xMin * scale + sx) - 1;
                int y0 = cast(int)(gs.yMin * scale + sy) - 1;
                int x1 = cast(int)(gs.xMax * scale + sx) + 2;
                int y1 = cast(int)(gs.yMax * scale + sy) + 2;
                int bw = x1 - x0;
                int bh = y1 - y0;
                if (bw > 80) bw = 80;
                if (bh > 80) bh = 80;

                uint nEdges = buildEdgesFromContours(
                    g_points.ptr, g_contourLens.ptr, numContours,
                    scale, scale, sx, sy, false, g_edges.ptr, MAX_EDGES
                );

                rasterizeGlyphEdges(g_bitmap.ptr, bw, bh, x0, y0, g_edges.ptr, nEdges);

                checksum = fnv1a64_u64(checksum, cast(ulong)nEdges);
                checksum = fnv1a64_u64(checksum, (cast(ulong)bw << 16) | cast(ulong)bh);
                checksum = fnv1a64_bytes(checksum, g_bitmap.ptr, cast(uint)(bw * bh));
            }
        }
    }

    return checksum;
}
