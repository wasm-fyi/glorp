module workload;

import ub_types;
import zorder;
import bptree;

private ulong bruteForceRangeQuery(
    const PointND* pts,
    uint nPts,
    const ref BoxND box,
    uint dims,
    out uint outCount
) nothrow @nogc {
    outCount = 0;
    ulong xorSum = 0;
    for (uint i = 0; i < nPts; i++) {
        if (boxContainsSimd(pts[i], box, dims)) {
            outCount++;
            xorSum ^= pts[i].payload;
        }
    }
    return xorSum;
}

private ulong runDimensionSuite(
    uint dims,
    uint bitsPerDim,
    uint numPoints,
    uint numQueries,
    ulong seed,
    ref uint outMismatches
) nothrow @nogc {
    UBTree tree;
    ubTreeInit(tree, dims, bitsPerDim);

    PointND* pts = cast(PointND*)ubCalloc(numPoints, PointND.sizeof);
    uint coordMask = (bitsPerDim == 32) ? 0xFFFFFFFFu : ((1u << bitsPerDim) - 1u);
    ulong rng = seed;

    // Generate clustered hotspots + uniform background points
    enum uint NUM_CLUSTERS = 8;
    uint[MAX_DIMS][NUM_CLUSTERS] centers;
    for (uint c = 0; c < NUM_CLUSTERS; c++) {
        for (uint d = 0; d < dims; d++) {
            centers[c][d] = cast(uint)(splitmix64(rng) & coordMask);
        }
    }

    for (uint i = 0; i < numPoints; i++) {
        PointND pt;
        memset(&pt, 0, PointND.sizeof);
        if ((i & 3u) != 0u) {
            uint cid = i % NUM_CLUSTERS;
            for (uint d = 0; d < dims; d++) {
                int delta = cast(int)((splitmix64(rng) & 0x3FFu) - 0x200);
                int v = cast(int)centers[cid][d] + delta;
                if (v < 0) v = 0;
                if (cast(uint)v > coordMask) v = cast(int)coordMask;
                pt.c[d] = cast(uint)v;
            }
        } else {
            for (uint d = 0; d < dims; d++) {
                pt.c[d] = cast(uint)(splitmix64(rng) & coordMask);
            }
        }
        // Guarantee unique Z-address by embedding low bits of index in dim 0 & payload
        pt.c[0] = (pt.c[0] & ~0x7FFu) | (i & 0x7FFu);
        if (dims > 1) {
            pt.c[1] = (pt.c[1] & ~0xFFu) | ((i >> 11) & 0xFFu);
        }
        pt.payload = splitmix64(rng) ^ (cast(ulong)i * 0x9E3779B97F4A7C15UL);
        pts[i] = pt;
        ubTreeInsert(tree, pt);
    }

    // Verify point lookups for sample points
    ulong queryDigest = 0xCBF29CE484222325UL;
    for (uint i = 0; i < numPoints; i += 37u) {
        ulong gotPayload = 0;
        bool ok = ubTreePointLookup(tree, pts[i].c.ptr, gotPayload);
        if (!ok || gotPayload != pts[i].payload) {
            outMismatches++;
        }
        queryDigest ^= gotPayload;
        queryDigest *= 0x100000001B3UL;
    }

    // Execute diverse multi-dimensional hyper-rectangle range queries
    // and cross-verify against brute force on every query!
    uint spanBase = coordMask >> 3;
    if (spanBase < 64u) spanBase = 64u;

    for (uint q = 0; q < numQueries; q++) {
        BoxND box;
        memset(&box, 0, BoxND.sizeof);
        uint anchor = (q * 193u) % numPoints;
        for (uint d = 0; d < dims; d++) {
            uint center = ((q & 1u) == 0u) ? pts[anchor].c[d] : cast(uint)(splitmix64(rng) & coordMask);
            uint halfW = spanBase + cast(uint)(splitmix64(rng) & (spanBase - 1u));
            // Narrow slice on alternating dimensions to force heavy Z-region jump pruning
            if (((q + d) & 3u) == 0u) {
                halfW >>= 3;
            }
            box.lo[d] = (center > halfW) ? (center - halfW) : 0u;
            uint hi = center + halfW;
            box.hi[d] = (hi > coordMask) ? coordMask : hi;
        }

        uint ubCount = 0;
        ulong ubXor = ubTreeRangeQuery(tree, box, ubCount);

        uint bfCount = 0;
        ulong bfXor = bruteForceRangeQuery(pts, numPoints, box, dims, bfCount);

        if (ubCount != bfCount || ubXor != bfXor) {
            outMismatches++;
        }

        queryDigest ^= ubXor ^ (cast(ulong)ubCount << 32);
        queryDigest *= 0x100000001B3UL;
    }

    ulong[10] telemetry = [
        tree.size,
        cast(ulong)tree.height,
        tree.stats.leaf_splits,
        tree.stats.internal_splits,
        tree.stats.range_hits,
        tree.stats.zregion_jumps,
        tree.stats.leaves_visited,
        tree.stats.leaves_skipped,
        tree.stats.simd_box_checks,
        queryDigest,
    ];
    return XXH64(telemetry.ptr, telemetry.sizeof, seed ^ cast(ulong)dims);
}

ulong runAllSuites() nothrow @nogc {
    uint mismatches = 0;
    ulong acc = 0x5A4F_5244_4552_0001UL;

    // 2D (24-bit coords = 48-bit Z-addr)
    acc ^= runDimensionSuite(2u, 24u, 3200u, 80u, 0x1111_2222_3333_4444UL, mismatches);
    // 3D (20-bit coords = 60-bit Z-addr)
    acc ^= runDimensionSuite(3u, 20u, 3200u, 80u, 0x2222_3333_4444_5555UL, mismatches);
    // 4D (20-bit coords = 80-bit Z-addr, spans 2 u64 words!)
    acc ^= runDimensionSuite(4u, 20u, 2800u, 70u, 0x3333_4444_5555_6666UL, mismatches);
    // 6D (24-bit coords = 144-bit Z-addr, spans all 3 u64 words!)
    acc ^= runDimensionSuite(6u, 24u, 2400u, 60u, 0x4444_5555_6666_7777UL, mismatches);

    if (mismatches != 0u) {
        return 0xDEAD_0000_0000_0000UL | cast(ulong)mismatches;
    }
    return XXH64(&acc, acc.sizeof, 0x9E37_79B9_7F4A_7C15UL);
}
