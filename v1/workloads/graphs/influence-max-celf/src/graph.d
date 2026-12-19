module graph;

extern(C) @nogc nothrow:

enum uint MAX_N = 256;
enum uint MAX_M = 3072;

struct Graph {
    uint n;
    uint m;
    uint[MAX_N + 1] rowPtr;
    uint[MAX_M] colIdx;
    // Fixed-point propagation probability in [0, 65536)
    uint[MAX_M] probQ16;
    // Pre-sampled 64 Monte Carlo live-edge realizations (1 bit per realization)
    ulong[MAX_M] activeMask;
}

struct EdgeTmp {
    uint u;
    uint v;
    uint probQ16;
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

uint popcount64(ulong x) {
    x = x - ((x >> 1) & 0x5555555555555555UL);
    x = (x & 0x3333333333333333UL) + ((x >> 2) & 0x3333333333333333UL);
    x = (x + (x >> 4)) & 0x0f0f0f0f0f0f0f0fUL;
    return cast(uint)((x * 0x0101010101010101UL) >> 56);
}

private void finalizeCsr(ref Graph g, EdgeTmp* edges, uint edgeCount, ref ulong rng) {
    for (uint i = 0; i <= g.n; i++) {
        g.rowPtr[i] = 0;
    }
    for (uint i = 0; i < edgeCount; i++) {
        g.rowPtr[edges[i].u + 1]++;
    }
    for (uint i = 0; i < g.n; i++) {
        g.rowPtr[i + 1] += g.rowPtr[i];
    }

    uint[MAX_N] pos;
    for (uint i = 0; i < g.n; i++) {
        pos[i] = g.rowPtr[i];
    }

    for (uint i = 0; i < edgeCount; i++) {
        uint u = edges[i].u;
        uint dst = pos[u]++;
        g.colIdx[dst] = edges[i].v;
        g.probQ16[dst] = edges[i].probQ16;

        ulong mask = 0;
        uint p = edges[i].probQ16;
        for (uint r = 0; r < 64; r++) {
            uint draw = cast(uint)(splitmix64(rng) & 0xFFFFUL);
            if (draw < p) {
                mask |= (1UL << r);
            }
        }
        g.activeMask[dst] = mask;
    }
    g.m = edgeCount;
}

void buildCommunityGraph(ref Graph g, uint n, uint communities, ulong seed) {
    if (n > MAX_N) n = MAX_N;
    g.n = n;
    ulong rng = seed;

    EdgeTmp[MAX_M] tmp;
    uint ec = 0;
    uint[MAX_N] inDeg;
    for (uint i = 0; i < n; i++) inDeg[i] = 0;

    uint perComm = n / communities;
    for (uint u = 0; u < n; u++) {
        uint cu = u / perComm;
        if (cu >= communities) cu = communities - 1;
        uint cStart = cu * perComm;
        uint cEnd = (cu + 1 == communities) ? n : (cu + 1) * perComm;
        uint cSpan = cEnd - cStart;

        // Intra-community edges (higher density for hub nodes u % perComm < 4)
        uint deg = ((u - cStart) < 3) ? 10 : 5;
        for (uint k = 0; k < deg && ec < MAX_M; k++) {
            uint v = cStart + cast(uint)(splitmix64(rng) % cSpan);
            if (v == u) continue;
            // Avoid duplicates in recent slice
            bool dup = false;
            for (uint t = (ec > deg ? ec - deg : 0); t < ec; t++) {
                if (tmp[t].u == u && tmp[t].v == v) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                tmp[ec].u = u;
                tmp[ec].v = v;
                tmp[ec].probQ16 = 0;
                ec++;
                inDeg[v]++;
            }
        }

        // Cross-community bridges
        if ((u % 4) == 0 && ec < MAX_M) {
            uint v = cast(uint)(splitmix64(rng) % n);
            if (v != u) {
                tmp[ec].u = u;
                tmp[ec].v = v;
                tmp[ec].probQ16 = 0;
                ec++;
                inDeg[v]++;
            }
        }
    }

    // Weighted Cascade model: p(u,v) = min(0.45, 1.2 / max(1, inDeg[v]))
    for (uint i = 0; i < ec; i++) {
        uint d = inDeg[tmp[i].v];
        if (d < 1) d = 1;
        uint p = (65536U * 6U) / (5U * d);
        if (p > 29491U) p = 29491U; // cap at ~0.45
        if (p < 3276U) p = 3276U;   // floor at 0.05
        tmp[i].probQ16 = p;
    }

    finalizeCsr(g, tmp.ptr, ec, rng);
}

void buildTrivalencyGraph(ref Graph g, uint n, ulong seed) {
    if (n > MAX_N) n = MAX_N;
    g.n = n;
    ulong rng = seed;

    EdgeTmp[MAX_M] tmp;
    uint ec = 0;
    uint[3] probs = [3932U, 9830U, 19660U]; // ~0.06, 0.15, 0.30

    for (uint u = 0; u < n; u++) {
        // Scale-free-like out-degree variance
        uint deg = ((u & 7) == 0) ? 12 : (((u & 3) == 0) ? 7 : 4);
        for (uint k = 0; k < deg && ec < MAX_M; k++) {
            // Bias towards lower-index core influencers
            ulong r = splitmix64(rng);
            uint v;
            if ((r & 3) == 0) {
                v = cast(uint)((r >> 8) % (n / 4));
            } else {
                v = cast(uint)((r >> 8) % n);
            }
            if (v == u) continue;
            bool dup = false;
            for (uint t = (ec > deg ? ec - deg : 0); t < ec; t++) {
                if (tmp[t].u == u && tmp[t].v == v) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                tmp[ec].u = u;
                tmp[ec].v = v;
                tmp[ec].probQ16 = probs[cast(uint)((splitmix64(rng) >> 4) % 3)];
                ec++;
            }
        }
    }

    finalizeCsr(g, tmp.ptr, ec, rng);
}
