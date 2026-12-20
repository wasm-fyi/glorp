module main;

import core.simd;
import lct;

enum uint REF_N = 96;
enum uint MST_VERTS = 1024;
enum uint MST_EDGES = 3072;

__gshared bool[REF_N * REF_N] g_refAdj;
__gshared bool[REF_N] g_refVis;

struct EdgeRec {
    uint u;
    uint v;
    uint w;
    bool inMst;
}

__gshared EdgeRec[MST_EDGES] g_edges;
__gshared uint[256] g_probeNodes;

ulong fnvMix(ulong h, ulong v) @nogc nothrow {
    return (h ^ v) * 1099511628211UL;
}

uint xorshift32(ref uint s) @nogc nothrow {
    uint x = s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    s = x;
    return x;
}

bool refDfsPath(uint u, uint target, uint n, out uint outLen, out uint outSum, out uint outMax, out uint outXor) @nogc nothrow {
    g_refVis[u] = true;
    uint val = g_nodes[u].val;
    if (u == target) {
        outLen = 1;
        outSum = val;
        outMax = val;
        outXor = val;
        return true;
    }
    for (uint w = 1; w <= n; w++) {
        if (g_refAdj[u * REF_N + w] && !g_refVis[w]) {
            uint cl, cs, cm, cx;
            if (refDfsPath(w, target, n, cl, cs, cm, cx)) {
                outLen = cl + 1;
                outSum = cs + val;
                outMax = val > cm ? val : cm;
                outXor = cx ^ val;
                return true;
            }
        }
    }
    outLen = 0; outSum = 0; outMax = 0; outXor = 0;
    return false;
}

extern(C) ulong benchmark() @nogc nothrow {
    glorp_heap_reset();
    ulong hash = 14695981039346656037UL;
    uint rng = 0xCAFE1234;

    // Phase 1: Cross-validate LCT link/cut/evert/pathMax against DFS reference on 95 nodes (1..95)
    uint nRef = REF_N - 1;
    lctInit(nRef);
    for (uint i = 0; i < REF_N * REF_N; i++) g_refAdj[i] = false;
    for (uint v = 1; v <= nRef; v++) {
        lctSetVal(v, ((xorshift32(rng) & 1023) + 1));
    }

    struct RefEdge { uint u, v; }
    RefEdge[256] active;
    uint actN = 0;

    for (uint step = 0; step < 500; step++) {
        uint r = xorshift32(rng);
        if ((r % 10) < 6 || actN == 0) {
            uint u = 1 + (r % nRef);
            uint v = 1 + (xorshift32(rng) % nRef);
            bool okLct = linkNodes(u, v);

            for (uint i = 1; i <= nRef; i++) g_refVis[i] = false;
            uint dl, ds, dm, dx;
            bool wasConn = (u == v) || refDfsPath(u, v, nRef, dl, ds, dm, dx);
            if (okLct == wasConn) return 0xDEAD0001;
            if (okLct) {
                g_refAdj[u * REF_N + v] = true;
                g_refAdj[v * REF_N + u] = true;
                active[actN++] = RefEdge(u, v);
            }
        } else if ((r % 10) < 9) {
            uint idx = xorshift32(rng) % actN;
            RefEdge e = active[idx];
            active[idx] = active[--actN];
            if (!cutNodes(e.u, e.v)) return 0xDEAD0002;
            g_refAdj[e.u * REF_N + e.v] = false;
            g_refAdj[e.v * REF_N + e.u] = false;
        } else {
            uint v = 1 + (xorshift32(rng) % nRef);
            uint nv = (xorshift32(rng) & 2047) + 1;
            updateNode(v, nv);
        }

        if ((step & 7) == 7) {
            uint a = 1 + (xorshift32(rng) % nRef);
            uint b = 1 + (xorshift32(rng) % nRef);
            for (uint i = 1; i <= nRef; i++) g_refVis[i] = false;
            uint dl, ds, dm, dx;
            bool refConn = refDfsPath(a, b, nRef, dl, ds, dm, dx);
            bool lctConn = connected(a, b);
            if (refConn != lctConn) return 0xDEAD0003;
            if (lctConn) {
                uint maxId;
                uint4 got = queryPath(a, b, maxId);
                if (got[0] != dl || got[1] != ds || got[2] != dm || got[3] != dx) {
                    return 0xDEAD0004;
                }
                if (g_nodes[maxId].val != dm) return 0xDEAD0005;
                hash = fnvMix(hash, (cast(ulong)got[1] << 32) | cast(ulong)got[2]);
            }
        }
    }

    // Phase 2: Dynamic MST maintenance on 1024 vertices + 3072 edge-proxy nodes
    // Nodes 1..MST_VERTS are vertices (val=0); nodes MST_VERTS+1..MST_VERTS+MST_EDGES are edge proxies (val=weight)
    lctInit(MST_VERTS + MST_EDGES);
    for (uint v = 1; v <= MST_VERTS; v++) {
        lctSetVal(v, 0);
    }

    ulong mstWeight = 0;
    uint mstEdgeCount = 0;

    for (uint e = 0; e < MST_EDGES; e++) {
        uint u = 1 + (xorshift32(rng) % MST_VERTS);
        uint v = 1 + (xorshift32(rng) % MST_VERTS);
        if (v == u) v = (u % MST_VERTS) + 1;
        uint w = 1 + (xorshift32(rng) & 4095);
        g_edges[e] = EdgeRec(u, v, w, false);

        uint eNode = MST_VERTS + 1 + e;
        lctSetVal(eNode, w);

        if (!connected(u, v)) {
            if (!linkNodes(u, eNode) || !linkNodes(v, eNode)) return 0xDEAD0006;
            g_edges[e].inMst = true;
            mstWeight += w;
            mstEdgeCount++;
        } else {
            uint maxId;
            uint4 pAgg = queryPath(u, v, maxId);
            uint maxW = pAgg[2];
            if (w < maxW && maxId > MST_VERTS) {
                uint oldIdx = maxId - MST_VERTS - 1;
                EdgeRec* oe = &g_edges[oldIdx];
                if (!cutNodes(oe.u, maxId) || !cutNodes(oe.v, maxId)) return 0xDEAD0007;
                oe.inMst = false;
                mstWeight -= oe.w;

                if (!linkNodes(u, eNode) || !linkNodes(v, eNode)) return 0xDEAD0008;
                g_edges[e].inMst = true;
                mstWeight += w;
            }
        }

        // Periodically delete an active MST edge to test dynamic cut + re-evert
        if ((e & 63) == 63 && mstEdgeCount > 10) {
            uint probe = xorshift32(rng) % (e + 1);
            for (uint k = 0; k <= e; k++) {
                uint idx = (probe + k) % (e + 1);
                if (g_edges[idx].inMst) {
                    uint eid = MST_VERTS + 1 + idx;
                    if (!cutNodes(g_edges[idx].u, eid) || !cutNodes(g_edges[idx].v, eid)) return 0xDEAD0009;
                    g_edges[idx].inMst = false;
                    mstWeight -= g_edges[idx].w;
                    mstEdgeCount--;
                    break;
                }
            }
        }
    }

    // Batch query path-max across 256 vertex pairs + SIMD128 threshold count
    for (uint i = 0; i < 256; i++) {
        uint a = 1 + (xorshift32(rng) % MST_VERTS);
        uint b = 1 + (xorshift32(rng) % MST_VERTS);
        if (connected(a, b)) {
            uint maxId;
            uint4 q = queryPath(a, b, maxId);
            g_probeNodes[i] = b;
            hash = fnvMix(hash, (cast(ulong)q[0] << 32) | cast(ulong)q[2]);
        } else {
            makeRoot(a);
            access(a);
            g_probeNodes[i] = a;
        }
    }

    uint highCnt = simdCountHighMax(g_probeNodes.ptr, 256, 2048);
    hash = fnvMix(hash, mstWeight);
    hash = fnvMix(hash, (cast(ulong)mstEdgeCount << 32) | cast(ulong)highCnt);
    return hash;
}
