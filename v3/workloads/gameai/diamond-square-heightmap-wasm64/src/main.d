module main;

import core.simd;
import terrain;

@nogc nothrow:

__gshared float[GRID_LEN] g_height = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

extern(C) ulong benchmark() {
    ulong hash = 14695981039346656037UL;

    immutable ulong[3] seeds = [
        0x1A2B3C4D5E6F7788UL,
        0x9988776655443322UL,
        0xCAFEBABE12345678UL,
    ];
    immutable float[3] roughness = [0.54f, 0.58f, 0.63f];
    immutable float[3] seaDrops = [0.22f, 0.28f, 0.18f];
    immutable float[3] radii = [0.92f, 0.85f, 1.05f];

    for (int bi = 0; bi < 3; ++bi) {
        generateDiamondSquare(g_height.ptr, seeds[bi], roughness[bi], 0.85f);

        // Verify periodic wrap-around seam equality before island shaping.
        for (int i = 0; i <= N; ++i) {
            if (g_height[i] != g_height[N * GRID_STRIDE + i]) {
                return 0xDEAD0001UL;
            }
            if (g_height[i * GRID_STRIDE] != g_height[i * GRID_STRIDE + N]) {
                return 0xDEAD0002UL;
            }
        }

        shapeIslandSIMD(g_height.ptr, seaDrops[bi], radii[bi]);

        uint waterCells = 0;
        uint highlandCells = 0;
        float4 slopeSum = splat4(0.0f);
        float4 scale = splat4(65535.0f);

        for (int y = 0; y < N; ++y) {
            int row = y * GRID_STRIDE;
            int rowNext = (y + 1) * GRID_STRIDE;
            for (int x = 0; x < N; x += 4) {
                float4 c = make4(g_height[row + x], g_height[row + x + 1], g_height[row + x + 2], g_height[row + x + 3]);
                float4 rx = make4(g_height[row + x + 1], g_height[row + x + 2], g_height[row + x + 3], g_height[row + x + 4]);
                float4 dy = make4(g_height[rowNext + x], g_height[rowNext + x + 1], g_height[rowNext + x + 2], g_height[rowNext + x + 3]);

                float4 gx = rx - c;
                float4 gy = dy - c;
                slopeSum += gx * gx + gy * gy;

                float4 qf = c * scale;
                foreach (lane; 0 .. 4) {
                    float val = c[lane];
                    if (val < 0.25f) waterCells++;
                    else if (val > 0.68f) highlandCells++;
                    float qx = qf[lane];
                    if (qx < 0.0f) qx = 0.0f;
                    if (qx > 65535.0f) qx = 65535.0f;
                    int qi = cast(int)qx;
                    hash = fnv1a64(hash, cast(ulong)qi);
                }
            }
        }

        hash = fnv1a64(hash, cast(ulong)waterCells);
        hash = fnv1a64(hash, cast(ulong)highlandCells);
        foreach (lane; 0 .. 4) {
            int gs = cast(int)(slopeSum[lane] * 1000.0f);
            hash = fnv1a64(hash, cast(ulong)gs);
        }
    }

    return hash;
}
