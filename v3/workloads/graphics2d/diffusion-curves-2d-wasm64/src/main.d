module main;

import core.simd;
import raster_bc;
import multigrid;

@nogc nothrow:

align(16) __gshared float4[TOTAL_PYRAMID_CELLS] g_uPyr = void;
align(16) __gshared float4[TOTAL_PYRAMID_CELLS] g_rhsPyr = void;
align(16) __gshared float4[GRID_PIXELS] g_scratch = void;
__gshared ubyte[TOTAL_PYRAMID_CELLS] g_maskPyr = void;
__gshared DiffusionCurve[16] g_curves = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

extern(C) ulong benchmark() {
    size_t numCurves = buildVectorScene(g_curves.ptr);
    rasterizeCurveBC(g_curves.ptr, numCurves, g_uPyr.ptr, g_maskPyr.ptr);
    solveMultigridPyramid(g_uPyr.ptr, g_rhsPyr.ptr, g_maskPyr.ptr, g_scratch.ptr);

    // Quantize solved 128x128 RGBA float4 field to 8-bit channels with saturating clamp
    ulong h = 14695981039346656037UL;
    float4 scale = splat4(255.0f);
    float4 half = splat4(0.5f);

    for (size_t i = 0; i < GRID_PIXELS; ++i) {
        float4 px = g_uPyr[i] * scale + half;
        uint packed = 0;
        foreach (ch; 0 .. 4) {
            float v = px[ch];
            if (v < 0.0f) v = 0.0f;
            if (v > 255.0f) v = 255.0f;
            int q = cast(int) v;
            packed |= (cast(uint) q) << (ch * 8);
        }
        h = fnv1a64(h, packed);
    }

    // Also include Laplace residual check on interior pixels
    float totalRes = 0.0f;
    for (size_t y = 1; y + 1 < GRID_SIZE; ++y) {
        for (size_t x = 1; x + 1 < GRID_SIZE; ++x) {
            size_t idx = y * GRID_SIZE + x;
            if (g_maskPyr[idx] != 0) continue;
            float4 lap = g_uPyr[idx - GRID_SIZE] + g_uPyr[idx + GRID_SIZE] +
                         g_uPyr[idx - 1] + g_uPyr[idx + 1] - g_uPyr[idx] * splat4(4.0f);
            float4 lap2 = lap * lap;
            totalRes += lap2[0] + lap2[1] + lap2[2];
        }
    }
    h = fnv1a64(h, cast(ulong) cast(long)(totalRes * 1000.0f));
    return h;
}
