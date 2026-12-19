module main;

import types;
import graph_gen;
import simplex;

@nogc nothrow:

ulong foldStats(ulong h, const ref SolveStats st) {
    if (st.status != SolveStatus.OPTIMAL) {
        return 0xDEAD_0000_0000_0000UL | cast(ulong)st.status;
    }
    h = fnv1a64(h, cast(ulong)st.totalCost);
    h = fnv1a64(h, cast(ulong)cast(uint)st.totalFlowSum);
    h = fnv1a64(h, st.flowHash);
    h = fnv1a64(h, (cast(ulong)cast(uint)st.pivots << 32) ^ cast(ulong)cast(uint)st.flips);
    h = fnv1a64(h, (cast(ulong)cast(uint)st.maxDepth << 32) ^ cast(ulong)cast(uint)st.degeneratePivots);
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // Instance 1: 384-node 6-layer capacitated transshipment network (Block-Search SIMD128)
    buildLayeredTransshipment(gWs, 0x51A0_2026_0001UL);
    SolveStats s1 = solveNetworkSimplex(gWs);
    if (s1.status != SolveStatus.OPTIMAL) return 0xDEAD_0001_0000_0000UL | cast(ulong)s1.status;
    h = foldStats(h, s1);

    // Instance 2: 400-node 20x20 grid circulation + negative-cost express highways (Candidate-List SIMD128)
    buildGridCirculation(gWs, 0x51A0_2026_0002UL);
    SolveStats s2 = solveNetworkSimplex(gWs);
    if (s2.status != SolveStatus.OPTIMAL) return 0xDEAD_0002_0000_0000UL | (cast(ulong)cast(uint)s2.totalCost << 8) | cast(ulong)s2.status;
    h = foldStats(h, s2);

    // Instance 3: 320-node hub-and-spoke supply chain with lower-bound contracts (Block-Search SIMD128)
    buildHubAndSpokeSupplyChain(gWs, 0x51A0_2026_0003UL);
    SolveStats s3 = solveNetworkSimplex(gWs);
    if (s3.status != SolveStatus.OPTIMAL) return 0xDEAD_0003_0000_0000UL | cast(ulong)s3.status;
    h = foldStats(h, s3);

    // Instance 4: 300-node dense capacitated bipartite + transit hybrid (Candidate-List SIMD128)
    buildDenseHybridTransport(gWs, 0x51A0_2026_0004UL);
    SolveStats s4 = solveNetworkSimplex(gWs);
    if (s4.status != SolveStatus.OPTIMAL) return 0xDEAD_0004_0000_0000UL | cast(ulong)s4.status;
    h = foldStats(h, s4);

    // Instance 5: Second seed of layered transshipment with higher congestion
    buildLayeredTransshipment(gWs, 0x51A0_2026_0005UL);
    SolveStats s5 = solveNetworkSimplex(gWs);
    if (s5.status != SolveStatus.OPTIMAL) return 0xDEAD_0005_0000_0000UL | cast(ulong)s5.status;
    h = foldStats(h, s5);

    // Instance 6: Second seed of grid circulation
    buildGridCirculation(gWs, 0x51A0_2026_0006UL);
    SolveStats s6 = solveNetworkSimplex(gWs);
    if (s6.status != SolveStatus.OPTIMAL) return 0xDEAD_0006_0000_0000UL | cast(ulong)s6.status;
    h = foldStats(h, s6);

    return h;
}
