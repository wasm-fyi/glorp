module graph;

@nogc nothrow:

enum uint MAX_V = 2048;
enum uint MAX_E = 32768; // directed edges

struct Edge {
    uint u;
    uint v;
}

struct CsrGraph {
    uint numV;
    uint numE;
    uint s;
    uint t;
    uint[MAX_V + 1] offsets;
    uint[MAX_E] dst;
    uint[MAX_V] deg;
}

__gshared Edge[MAX_E] gEdgeBuf;
__gshared uint[MAX_V] gCursor;

ulong splitmix64(ref ulong state) @trusted {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

void addUndirectedEdge(ref uint ecnt, uint u, uint v) {
    if (u == v || ecnt + 2 > MAX_E) return;
    gEdgeBuf[ecnt] = Edge(u, v);
    gEdgeBuf[ecnt + 1] = Edge(v, u);
    ecnt += 2;
}

void finalizeCsr(CsrGraph* g, uint numV, uint ecnt, uint s, uint t) {
    g.numV = numV;
    g.numE = ecnt;
    g.s = s;
    g.t = t;
    for (uint i = 0; i <= numV; i++) g.offsets[i] = 0;
    for (uint i = 0; i < numV; i++) g.deg[i] = 0;

    for (uint e = 0; e < ecnt; e++) {
        g.deg[gEdgeBuf[e].u] += 1;
    }

    uint sum = 0;
    for (uint i = 0; i < numV; i++) {
        g.offsets[i] = sum;
        gCursor[i] = sum;
        sum += g.deg[i];
    }
    g.offsets[numV] = sum;

    for (uint e = 0; e < ecnt; e++) {
        uint u = gEdgeBuf[e].u;
        uint pos = gCursor[u];
        gCursor[u] = pos + 1;
        g.dst[pos] = gEdgeBuf[e].v;
    }
}

// Whitney open-ear decomposition + random chords (guaranteed biconnected!)
void genBiconnectedEarGraph(CsrGraph* g, uint targetV, uint maxEarLen, uint extraChords, ulong seed) {
    if (targetV > MAX_V) targetV = MAX_V;
    if (targetV < 6) targetV = 6;
    ulong rng = seed;
    uint ecnt = 0;

    uint s = 0;
    uint t = 1;
    uint baseCycle = 6;
    // Initial cycle: 0 - 1 - 2 - 3 - 4 - 5 - 0 (contains edge (0, 1) = (s, t))
    for (uint i = 0; i < baseCycle; i++) {
        addUndirectedEdge(ecnt, i, (i + 1) % baseCycle);
    }

    uint curN = baseCycle;
    while (curN < targetV) {
        uint earNodes = 1 + cast(uint)(splitmix64(rng) % maxEarLen);
        if (curN + earNodes > targetV) earNodes = targetV - curN;

        uint a = cast(uint)(splitmix64(rng) % curN);
        uint b = cast(uint)(splitmix64(rng) % (curN - 1));
        if (b >= a) b += 1;

        uint prev = a;
        for (uint k = 0; k < earNodes; k++) {
            uint nv = curN++;
            addUndirectedEdge(ecnt, prev, nv);
            prev = nv;
        }
        addUndirectedEdge(ecnt, prev, b);
    }

    for (uint c = 0; c < extraChords; c++) {
        uint u = cast(uint)(splitmix64(rng) % curN);
        uint v = cast(uint)(splitmix64(rng) % curN);
        if (u != v) addUndirectedEdge(ecnt, u, v);
    }

    finalizeCsr(g, curN, ecnt, s, t);
}

// Planar-like triangulated grid cylinder (biconnected, s=0, t=1)
void genTriangulatedGrid(CsrGraph* g, uint rows, uint cols, ulong seed) {
    uint numV = rows * cols;
    if (numV > MAX_V) numV = MAX_V;
    ulong rng = seed;
    uint ecnt = 0;

    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols; c++) {
            uint u = r * cols + c;
            uint cNext = (c + 1) % cols;
            addUndirectedEdge(ecnt, u, r * cols + cNext);
            if (r + 1 < rows) {
                uint d = (r + 1) * cols + c;
                uint dr = (r + 1) * cols + cNext;
                addUndirectedEdge(ecnt, u, d);
                if (((r + c + cast(uint)(splitmix64(rng) & 1)) & 1) == 0) {
                    addUndirectedEdge(ecnt, u, dr);
                } else {
                    addUndirectedEdge(ecnt, r * cols + cNext, d);
                }
            }
        }
    }
    finalizeCsr(g, numV, ecnt, 0, 1);
}
