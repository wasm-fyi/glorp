module bron_kerbosch;

import bitset256;

@nogc nothrow:

enum int MAX_N = 256;

struct CliqueStats {
    uint totalCliques;
    uint maxSize;
    uint invalidCliques;
    uint[32] sizeHist;
    ulong cliqueHash;
}

struct Graph256 {
    @nogc nothrow:
    int n;
    align(16) Bitset256[MAX_N] adj;
    int[MAX_N] deg;

    void clear(int numVerts) {
        n = numVerts;
        foreach (i; 0 .. MAX_N) {
            adj[i] = Bitset256.empty();
            deg[i] = 0;
        }
    }

    void addEdge(int u, int v) {
        if (u == v || u < 0 || v < 0 || u >= n || v >= n) return;
        if (!adj[u].testBit(v)) {
            adj[u].setBit(v);
            adj[v].setBit(u);
            deg[u]++;
            deg[v]++;
        }
    }
}

private bool isMaximalClique(const Graph256* g, const ref Bitset256 r) {
    // Every vertex outside R must NOT be adjacent to all vertices in R
    Bitset256 common = Bitset256.empty();
    foreach (i; 0 .. g.n) {
        common.setBit(i);
    }
    ulong[4] words = [r.lo[0], r.lo[1], r.hi[0], r.hi[1]];
    foreach (w; 0 .. 4) {
        ulong bits = words[w];
        int base = w * 64;
        while (bits != 0UL) {
            int b = ctz64(bits);
            bits &= bits - 1UL;
            int v = base + b;
            common = common.opAnd(g.adj[v]);
        }
    }
    common = common.opAndNot(r);
    return common.isEmpty();
}

private void bkTomita(
    const Graph256* g,
    CliqueStats* stats,
    Bitset256 r,
    Bitset256 p,
    Bitset256 x
) {
    if (p.isEmpty() && x.isEmpty()) {
        uint sz = cast(uint)r.popcount();
        stats.totalCliques++;
        if (sz > stats.maxSize) stats.maxSize = sz;
        uint bucket = (sz < 32) ? sz : 31;
        stats.sizeHist[bucket]++;
        if (!isMaximalClique(g, r)) {
            stats.invalidCliques++;
        }
        stats.cliqueHash = r.hashWords(stats.cliqueHash ^ sz);
        return;
    }

    // Tomita pivoting: choose u in (P | X) maximizing |P & N(u)|
    Bitset256 px = p.opOr(x);
    int pivot = -1;
    int bestCover = -1;
    ulong[4] pxWords = [px.lo[0], px.lo[1], px.hi[0], px.hi[1]];
    foreach (w; 0 .. 4) {
        ulong bits = pxWords[w];
        int base = w * 64;
        while (bits != 0UL) {
            int b = ctz64(bits);
            bits &= bits - 1UL;
            int u = base + b;
            int cover = p.intersectPopcount(g.adj[u]);
            if (cover > bestCover) {
                bestCover = cover;
                pivot = u;
            }
        }
    }

    Bitset256 cand = (pivot >= 0) ? p.opAndNot(g.adj[pivot]) : p;
    ulong[4] candWords = [cand.lo[0], cand.lo[1], cand.hi[0], cand.hi[1]];
    foreach (w; 0 .. 4) {
        ulong bits = candWords[w];
        int base = w * 64;
        while (bits != 0UL) {
            int b = ctz64(bits);
            bits &= bits - 1UL;
            int v = base + b;

            Bitset256 nextR = r;
            nextR.setBit(v);
            Bitset256 nextP = p.opAnd(g.adj[v]);
            Bitset256 nextX = x.opAnd(g.adj[v]);
            bkTomita(g, stats, nextR, nextP, nextX);

            p.clearBit(v);
            x.setBit(v);
        }
    }
}

void enumerateMaximalCliques(const Graph256* g, CliqueStats* stats) {
    stats.totalCliques = 0;
    stats.maxSize = 0;
    stats.invalidCliques = 0;
    foreach (ref h; stats.sizeHist) h = 0;
    stats.cliqueHash = 14695981039346656037UL;

    // Degeneracy ordering (minimum-degree peel) for outer loop
    int[MAX_N] curDeg;
    bool[MAX_N] removed;
    int[MAX_N] order;
    foreach (i; 0 .. g.n) {
        curDeg[i] = g.deg[i];
        removed[i] = false;
    }

    foreach (step; 0 .. g.n) {
        int bestV = -1;
        int bestD = 0x7FFFFFFF;
        foreach (v; 0 .. g.n) {
            if (!removed[v] && curDeg[v] < bestD) {
                bestD = curDeg[v];
                bestV = v;
            }
        }
        order[step] = bestV;
        removed[bestV] = true;
        ulong[4] adjW = [g.adj[bestV].lo[0], g.adj[bestV].lo[1], g.adj[bestV].hi[0], g.adj[bestV].hi[1]];
        foreach (w; 0 .. 4) {
            ulong bits = adjW[w];
            int base = w * 64;
            while (bits != 0UL) {
                int b = ctz64(bits);
                bits &= bits - 1UL;
                int u = base + b;
                if (!removed[u]) curDeg[u]--;
            }
        }
    }

    Bitset256 later = Bitset256.empty();
    foreach (i; 0 .. g.n) later.setBit(i);
    Bitset256 earlier = Bitset256.empty();

    foreach (step; 0 .. g.n) {
        int v = order[step];
        later.clearBit(v);

        Bitset256 r = Bitset256.empty();
        r.setBit(v);
        Bitset256 p = g.adj[v].opAnd(later);
        Bitset256 x = g.adj[v].opAnd(earlier);
        bkTomita(g, stats, r, p, x);

        earlier.setBit(v);
    }
}
