module main;

import math_det;
import bridson;

extern(C) @nogc nothrow:

struct Scenario {
    double width;
    double height;
    double radius;
    uint k;
    TerrainMask mask;
    ulong seed;
}

ulong benchmark() {
    Scenario[4] scenarios = [
        Scenario(512.0, 512.0, 14.0, 30, TerrainMask.OPEN_MEADOW,  0x11a2b3c4d5e6f701UL),
        Scenario(512.0, 512.0,  9.5, 30, TerrainMask.RIVER_VALLEY, 0x22b3c4d5e6f70812UL),
        Scenario(480.0, 480.0,  7.5, 24, TerrainMask.CRATER_RIDGE, 0x33c4d5e6f7081923UL),
        Scenario(512.0, 512.0,  6.5, 24, TerrainMask.ARCHIPELAGO,  0x44d5e6f708192a34UL),
    ];

    ulong h = 14695981039346656037UL;

    for (uint s = 0; s < scenarios.length; s++) {
        ScatterStats st = runBridsonScatter(
            scenarios[s].width,
            scenarios[s].height,
            scenarios[s].radius,
            scenarios[s].k,
            scenarios[s].mask,
            scenarios[s].seed
        );

        if (st.invariantOk == 0) {
            return 0xBAD00000UL | cast(ulong)s;
        }

        h = fnv1a64(h, cast(ulong)st.count);
        h = fnv1a64(h, cast(ulong)st.attempts);
        h = fnv1a64(h, cast(ulong)st.rejectedMask);
        h = fnv1a64(h, cast(ulong)st.rejectedDist);
        h = fnv1a64(h, cast(ulong)cast(long)(st.minDistObserved * 1024.0));

        for (uint i = 0; i < st.count; i++) {
            ulong qx = cast(ulong)cast(long)(g_ws.points[i].x * 256.0);
            ulong qy = cast(ulong)cast(long)(g_ws.points[i].y * 256.0);
            h = fnv1a64(h, (qx << 32) ^ qy);
        }
    }

    return h;
}
