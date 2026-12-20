module verify_arb;

import types;
import chu_liu;

@nogc nothrow:

struct VerifierScratch {
    int[MAX_V] head;
    int[MAX_V] nextEdge;
    int[MAX_V] toNode;
    int[MAX_V] queue;
    ubyte[MAX_V] visited;
}

__gshared VerifierScratch gVerify = void;

ArbResult verifyArborescence(ref const ChuLiuWorkspace ws, long expectedTotal, int cycles, int merges) {
    ArbResult res;
    res.totalWeight = expectedTotal;
    res.cyclesContracted = cycles;
    res.heapMerges = merges;
    res.reachableCount = 0;
    res.verified = true;
    res.treeDigest = fnvInit();

    for (int i = 0; i < ws.n; ++i) {
        gVerify.head[i] = -1;
        gVerify.visited[i] = 0;
    }

    long sumW = 0;
    int edgeCount = 0;

    for (int v = 0; v < ws.n; ++v) {
        int pe = ws.parentEdge[v];
        if (v == ws.root) {
            if (pe != -1) res.verified = false;
            continue;
        }
        if (pe < 0 || pe >= ws.m) {
            res.verified = false;
            continue;
        }
        int u = ws.edges[pe].u;
        int tv = ws.edges[pe].v;
        if (tv != v || u < 0 || u >= ws.n) {
            res.verified = false;
            continue;
        }
        sumW += ws.edges[pe].w;
        edgeCount++;

        gVerify.toNode[v] = v;
        gVerify.nextEdge[v] = gVerify.head[u];
        gVerify.head[u] = v;

        res.treeDigest = fnvMix(res.treeDigest, cast(ulong)pe);
        res.treeDigest = fnvMix(res.treeDigest, cast(ulong)ws.edges[pe].w);
    }

    if (sumW != expectedTotal || edgeCount != ws.n - 1) {
        res.verified = false;
    }

    // BFS from root along chosen parent edges to verify reachability and acyclicity
    int qh = 0;
    int qt = 0;
    gVerify.visited[ws.root] = 1;
    gVerify.queue[qt++] = ws.root;
    while (qh < qt) {
        int u = gVerify.queue[qh++];
        for (int e = gVerify.head[u]; e != -1; e = gVerify.nextEdge[e]) {
            int v = gVerify.toNode[e];
            if (gVerify.visited[v]) {
                res.verified = false;
            } else {
                gVerify.visited[v] = 1;
                gVerify.queue[qt++] = v;
            }
        }
    }

    res.reachableCount = qt;
    if (qt != ws.n) {
        res.verified = false;
    }
    return res;
}
