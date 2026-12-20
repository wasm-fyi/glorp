module main;

import types;
import distance;
import acs;
import instances;

@nogc nothrow:

__gshared ACSWorkspace gWs;

ulong fnv1a64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

bool validateSolution(ref const ACSWorkspace ws) {
    int n = ws.inst.numNodes;
    int nd = ws.inst.numDepots;
    ubyte[MAX_NODES] seen;
    for (int i = 0; i < n; ++i) seen[i] = 0;

    float sumCost = 0.0f;
    for (int ri = 0; ri < ws.bestSol.numRoutes; ++ri) {
        const Route* r = &ws.bestSol.routes[ri];
        if (r.depot < 0 || r.depot >= nd) return false;
        if (r.len <= 0 || r.len > MAX_ROUTE_LEN) return false;
        int load = 0;
        for (int i = 0; i < r.len; ++i) {
            int c = r.stops[i];
            if (c < nd || c >= n) return false;
            if (seen[c]) return false;
            seen[c] = 1;
            load += ws.inst.demand[c];
        }
        if (load != r.load || load > ws.inst.capacity) return false;
        sumCost += computeRouteCost(ws, *r);
    }
    for (int c = nd; c < n; ++c) {
        if (!seen[c]) return false;
    }
    float diff = sumCost - ws.bestSol.totalCost;
    if (diff < 0.0f) diff = -diff;
    return diff < 0.1f;
}

extern (C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // 3 multi-depot capacitated VRP instances
    struct Spec { int id; int nd; int nc; int cap; int iters; int ants; ulong seed; }
    Spec[3] specs = [
        Spec(1, 2, 36, 95, 45, 14, 0xAC50_0001_2026UL),
        Spec(2, 3, 48, 110, 40, 14, 0xAC50_0002_2026UL),
        Spec(3, 4, 60, 120, 35, 14, 0xAC50_0003_2026UL),
    ];

    for (int si = 0; si < 3; ++si) {
        // Zero workspace deterministically
        ubyte* p = cast(ubyte*)&gWs;
        for (size_t i = 0; i < ACSWorkspace.sizeof; ++i) p[i] = 0;

        buildClusteredMultiDepot(
            gWs.inst,
            specs[si].id,
            specs[si].nd,
            specs[si].nc,
            specs[si].cap,
            specs[si].seed
        );
        runACS(gWs, specs[si].iters, specs[si].ants, specs[si].seed ^ 0x55AA_1122_3344UL);

        if (!validateSolution(gWs)) {
            return 0xDEAD_0000_0000_0000UL | cast(ulong)specs[si].id;
        }

        h = fnv1a64(h, cast(ulong)specs[si].id);
        long qCost = cast(long)(gWs.bestSol.totalCost * 1000.0f + 0.5f);
        h = fnv1a64(h, cast(ulong)qCost);
        h = fnv1a64(h, cast(ulong)gWs.bestSol.numRoutes);
        h = fnv1a64(h, cast(ulong)gWs.improvements);
        h = fnv1a64(h, cast(ulong)gWs.twoOptSwaps);
        h = fnv1a64(h, cast(ulong)gWs.relocateMoves);

        for (int ri = 0; ri < gWs.bestSol.numRoutes; ++ri) {
            const Route* r = &gWs.bestSol.routes[ri];
            h = fnv1a64(h, cast(ulong)((r.depot << 16) | (r.len << 8) | r.load));
            for (int k = 0; k < r.len; ++k) {
                h = fnv1a64(h, cast(ulong)r.stops[k]);
            }
        }
    }

    return h;
}
