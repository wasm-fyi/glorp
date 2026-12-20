module main;

import dsu;
import boruvka;

@nogc nothrow:

__gshared BoruvkaWorkspace gWs;
__gshared BoruvkaResult gRes;

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnv1aMix(ulong h, ulong v) {
    ulong acc = h;
    for (uint s = 0; s < 64; s += 8) {
        acc ^= (v >> s) & 0xFFUL;
        acc *= 1099511628211UL;
    }
    return acc;
}

void generateWeightedGraph(ref BoruvkaWorkspace ws, uint n, uint mTarget, ulong seed, bool disconnected) {
    ws.n = n;
    ws.m = 0;
    ulong rng = seed;

    uint split = disconnected ? (n / 2) : n;

    // Guarantee spanning forest connectivity per component
    for (uint i = 1; i < split; i++) {
        uint p = cast(uint)(splitmix64(rng) % i);
        long w = cast(long)(splitmix64(rng) % 500UL) + 1;
        ws.edges[ws.m] = Edge(p, i, w, ws.m);
        ws.m++;
    }
    if (disconnected) {
        for (uint i = split + 1; i < n; i++) {
            uint p = split + cast(uint)(splitmix64(rng) % (i - split));
            long w = cast(long)(splitmix64(rng) % 500UL) + 1;
            ws.edges[ws.m] = Edge(p, i, w, ws.m);
            ws.m++;
        }
    }

    while (ws.m < mTarget && ws.m < MAX_E) {
        uint u = cast(uint)(splitmix64(rng) % n);
        uint v = cast(uint)(splitmix64(rng) % n);
        if (u == v) continue;
        if (disconnected && ((u < split) != (v < split))) continue;
        // Mix equal weights occasionally to stress deterministic tie-breaking
        long w = ((ws.m & 7) == 0)
            ? cast(long)(splitmix64(rng) % 25UL) + 1
            : cast(long)(splitmix64(rng) % 1000UL) + 1;
        ws.edges[ws.m] = Edge(u, v, w, ws.m);
        ws.m++;
    }
}

bool verifyKnownAnswers() {
    // 4-vertex diamond with equal-weight edges (tie-break test): MST must have 3 edges, total weight 3
    gWs.n = 4;
    gWs.m = 5;
    gWs.edges[0] = Edge(0, 1, 1, 0);
    gWs.edges[1] = Edge(1, 2, 1, 1);
    gWs.edges[2] = Edge(2, 3, 1, 2);
    gWs.edges[3] = Edge(3, 0, 1, 3);
    gWs.edges[4] = Edge(0, 2, 5, 4);

    runBoruvka(gWs, gRes);
    if (gRes.totalWeight != 3 || gRes.mstEdgeCount != 3 || gRes.numComponents != 1) {
        return false;
    }
    return true;
}

extern(C) ulong benchmark() {
    if (!verifyKnownAnswers()) {
        return 0xDEAD0001UL;
    }

    ulong checksum = 14695981039346656037UL;

    immutable uint[8] nList = [64, 128, 256, 384, 512, 768, 896, 1024];
    immutable uint[8] mList = [256, 600, 1200, 1800, 2400, 3200, 3600, 4096];

    for (uint tc = 0; tc < 8; tc++) {
        uint n = nList[tc];
        uint m = mList[tc];
        bool disc = (tc == 3 || tc == 6);
        ulong seed = 0x13579BDF2468ACE0UL ^ (cast(ulong)tc * 0x9E3779B97F4A7C15UL);

        generateWeightedGraph(gWs, n, m, seed, disc);
        runBoruvka(gWs, gRes);

        uint refCount = 0;
        long refWeight = runKruskalReference(gWs, refCount);
        if (gRes.totalWeight != refWeight || gRes.mstEdgeCount != refCount) {
            return 0xDEAD0010UL + tc;
        }
        // Boruvka rounds must be <= ceil(log2(N)) + 1
        if (gRes.rounds > 12) {
            return 0xDEAD0020UL + tc;
        }

        checksum = fnv1aMix(checksum, cast(ulong)gRes.totalWeight);
        checksum = fnv1aMix(checksum, gRes.mstEdgeCount);
        checksum = fnv1aMix(checksum, gRes.numComponents);
        checksum = fnv1aMix(checksum, gRes.rounds);
        checksum = fnv1aMix(checksum, gRes.edgeIdXor);
        for (uint r = 0; r < gRes.rounds; r++) {
            checksum = fnv1aMix(checksum, gRes.roundContracted[r]);
        }
    }

    return checksum;
}
