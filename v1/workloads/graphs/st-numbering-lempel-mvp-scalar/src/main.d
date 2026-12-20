module main;

import graph;
import st_num;

@nogc nothrow:

__gshared CsrGraph gGraph;

ulong fnv1a(ulong h, ulong v) {
    for (int i = 0; i < 8; i++) {
        h = (h ^ (v & 0xFFUL)) * 1099511628211UL;
        v >>= 8;
    }
    return h;
}

extern(C) ulong benchmark() {
    ulong acc = 0x53544E554D424552UL; // "STNUMBER"

    // 6 biconnected Whitney ear-decomposition graphs (320..1280 vertices)
    for (uint i = 0; i < 6; i++) {
        uint n = 320 + i * 192;
        uint maxEar = 3 + (i % 4);
        uint chords = n / 2 + i * 64;
        genBiconnectedEarGraph(&gGraph, n, maxEar, chords, 0x1020304050607080UL + i * 0x9e3779b97f4a7c15UL);
        StResult r = computeStNumbering(&gGraph);
        if (!r.valid) return 0;
        acc = fnv1a(acc, (cast(ulong)r.numV << 32) | (r.valid ? 1UL : 0UL));
        acc = fnv1a(acc, (cast(ulong)r.maxInDeg << 32) | cast(ulong)r.maxOutDeg);
        acc = fnv1a(acc, (cast(ulong)r.longestDagPath << 32) | (cast(ulong)r.plusFlips ^ cast(ulong)r.minusFlips));
        acc = fnv1a(acc, r.orderHash);
    }

    // 4 triangulated cylindrical grids
    for (uint i = 0; i < 4; i++) {
        uint rows = 16 + i * 8;
        uint cols = 20 + i * 4;
        genTriangulatedGrid(&gGraph, rows, cols, 0xCAFEBABE00112233UL + i * 0x517cc1b727220a95UL);
        StResult r = computeStNumbering(&gGraph);
        if (!r.valid) return 0;
        acc = fnv1a(acc, (cast(ulong)r.numV << 32) | (r.valid ? 1UL : 0UL));
        acc = fnv1a(acc, (cast(ulong)r.longestDagPath << 32) | cast(ulong)r.maxOutDeg);
        acc = fnv1a(acc, r.orderHash);
    }

    return acc;
}
