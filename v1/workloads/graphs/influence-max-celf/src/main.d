module main;

import graph;
import celf;

extern(C) @nogc nothrow:

__gshared Graph g_graph;
__gshared CelfWorkspace g_ws;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

ulong benchmark() {
    ulong digest = 14695981039346656037UL;

    // 1. Cross-verify CELF++ against exact naive greedy on 48-node community graph
    buildCommunityGraph(g_graph, 48, 4, 0x123456789ABCDEF0UL);
    CelfResult celfSmall = runCelfPlusPlus(g_graph, 6, g_ws);
    CelfResult greedySmall = runNaiveGreedy(g_graph, 6, g_ws);

    if (celfSmall.totalSpread != greedySmall.totalSpread) {
        return 0xDEAD000100000000UL | cast(ulong)celfSmall.totalSpread;
    }
    for (uint i = 0; i < celfSmall.k; i++) {
        if (celfSmall.marginalSpreads[i] != greedySmall.marginalSpreads[i]) {
            return 0xDEAD000200000000UL | cast(ulong)i;
        }
        if (i > 0 && celfSmall.marginalSpreads[i] > celfSmall.marginalSpreads[i - 1]) {
            return 0xDEAD000300000000UL | cast(ulong)i;
        }
    }
    digest = fnv1a64_u64(digest, celfSmall.totalSpread);

    // 2. Run CELF++ (k=12) on 192-node 6-community Weighted Cascade network
    buildCommunityGraph(g_graph, 192, 6, 0xCAFEBABE13370001UL);
    CelfResult r1 = runCelfPlusPlus(g_graph, 12, g_ws);
    if (r1.k != 12 || r1.evaluations >= 192 * 12) {
        return 0xDEAD000400000000UL | cast(ulong)r1.evaluations;
    }
    for (uint i = 1; i < r1.k; i++) {
        if (r1.marginalSpreads[i] > r1.marginalSpreads[i - 1]) {
            return 0xDEAD000500000000UL | cast(ulong)i;
        }
    }

    digest = fnv1a64_u64(digest, r1.totalSpread);
    digest = fnv1a64_u64(digest, r1.evaluations);
    digest = fnv1a64_u64(digest, r1.heapPops);
    for (uint i = 0; i < r1.k; i++) {
        digest = fnv1a64_u64(digest, (cast(ulong)r1.seeds[i] << 32) | r1.marginalSpreads[i]);
    }

    // 3. Run CELF++ (k=14) on 256-node Trivalency scale-free influence network
    buildTrivalencyGraph(g_graph, 256, 0x9E3779B97F4A7C15UL);
    CelfResult r2 = runCelfPlusPlus(g_graph, 14, g_ws);
    if (r2.k != 14 || r2.evaluations >= 256 * 14) {
        return 0xDEAD000600000000UL | cast(ulong)r2.evaluations;
    }
    for (uint i = 1; i < r2.k; i++) {
        if (r2.marginalSpreads[i] > r2.marginalSpreads[i - 1]) {
            return 0xDEAD000700000000UL | cast(ulong)i;
        }
    }

    digest = fnv1a64_u64(digest, r2.totalSpread);
    digest = fnv1a64_u64(digest, r2.evaluations);
    digest = fnv1a64_u64(digest, r2.heapPops);
    for (uint i = 0; i < r2.k; i++) {
        digest = fnv1a64_u64(digest, (cast(ulong)r2.seeds[i] << 32) | r2.marginalSpreads[i]);
    }

    return digest;
}
