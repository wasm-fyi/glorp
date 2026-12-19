module boruvka;

import dsu;

@nogc nothrow:

enum uint MAX_E = 4096;
enum uint MAX_ROUNDS = 16;

struct Edge {
    uint u;
    uint v;
    long w;
    uint id;
}

struct BoruvkaResult {
    long totalWeight;
    uint mstEdgeCount;
    uint numComponents;
    uint rounds;
    ulong edgeIdXor;
    uint[MAX_ROUNDS] roundContracted;
    uint[MAX_V] mstEdgeIds;
}

struct BoruvkaWorkspace {
    uint n;
    uint m;
    Edge[MAX_E] edges;
    Edge[MAX_E] sortTmp;
    Edge[MAX_E] kruskalBuf;
    int[MAX_V] cheapest;
    DSU uf;
    DSU ufRef;
}

bool edgeBetter(ref const Edge a, ref const Edge b) {
    if (a.w != b.w) return a.w < b.w;
    return a.id < b.id;
}

void runBoruvka(ref BoruvkaWorkspace ws, ref BoruvkaResult res) {
    uint n = ws.n;
    uint m = ws.m;

    ws.uf.init(n);
    res.totalWeight = 0;
    res.mstEdgeCount = 0;
    res.numComponents = n;
    res.rounds = 0;
    res.edgeIdXor = 0;

    for (uint r = 0; r < MAX_ROUNDS; r++) {
        res.roundContracted[r] = 0;
    }

    while (res.numComponents > 1 && res.rounds < MAX_ROUNDS) {
        for (uint i = 0; i < n; i++) {
            ws.cheapest[i] = -1;
        }

        // Round scan: find cheapest outgoing edge for every active component
        for (uint i = 0; i < m; i++) {
            uint ru = ws.uf.find(ws.edges[i].u);
            uint rv = ws.uf.find(ws.edges[i].v);
            if (ru == rv) continue;

            int cu = ws.cheapest[ru];
            if (cu < 0 || edgeBetter(ws.edges[i], ws.edges[cast(uint)cu])) {
                ws.cheapest[ru] = cast(int)i;
            }
            int cv = ws.cheapest[rv];
            if (cv < 0 || edgeBetter(ws.edges[i], ws.edges[cast(uint)cv])) {
                ws.cheapest[rv] = cast(int)i;
            }
        }

        uint addedThisRound = 0;
        for (uint v = 0; v < n; v++) {
            int ce = ws.cheapest[v];
            if (ce < 0) continue;
            uint eid = cast(uint)ce;
            uint ru = ws.uf.find(ws.edges[eid].u);
            uint rv = ws.uf.find(ws.edges[eid].v);
            if (ru != rv) {
                ws.uf.unite(ru, rv);
                res.totalWeight += ws.edges[eid].w;
                res.mstEdgeIds[res.mstEdgeCount++] = ws.edges[eid].id;
                res.edgeIdXor ^= (cast(ulong)ws.edges[eid].id * 0x9E3779B97F4A7C15UL);
                res.numComponents--;
                addedThisRound++;
            }
        }

        if (addedThisRound == 0) break;
        res.roundContracted[res.rounds++] = addedThisRound;
    }
}

// Deterministic merge sort for Kruskal cross-check
void sortEdges(Edge* arr, Edge* tmp, uint left, uint right) {
    if (right - left <= 1) return;
    uint mid = left + ((right - left) >> 1);
    sortEdges(arr, tmp, left, mid);
    sortEdges(arr, tmp, mid, right);

    uint i = left;
    uint j = mid;
    uint k = left;
    while (i < mid && j < right) {
        if (edgeBetter(arr[i], arr[j])) {
            tmp[k++] = arr[i++];
        } else {
            tmp[k++] = arr[j++];
        }
    }
    while (i < mid) tmp[k++] = arr[i++];
    while (j < right) tmp[k++] = arr[j++];
    for (uint p = left; p < right; p++) {
        arr[p] = tmp[p];
    }
}

long runKruskalReference(ref BoruvkaWorkspace ws, out uint edgeCount) {
    for (uint i = 0; i < ws.m; i++) {
        ws.sortTmp[i] = ws.edges[i];
    }
    sortEdges(&ws.sortTmp[0], &ws.kruskalBuf[0], 0, ws.m);

    ws.ufRef.init(ws.n);
    long total = 0;
    edgeCount = 0;
    for (uint i = 0; i < ws.m; i++) {
        if (ws.ufRef.unite(ws.sortTmp[i].u, ws.sortTmp[i].v)) {
            total += ws.sortTmp[i].w;
            edgeCount++;
        }
    }
    return total;
}
