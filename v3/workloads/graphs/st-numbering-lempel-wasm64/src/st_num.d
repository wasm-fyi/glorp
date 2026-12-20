module st_num;

import core.simd;
import graph;

@nogc nothrow:

struct StResult {
    uint numV;
    bool valid;
    uint maxInDeg;
    uint maxOutDeg;
    uint longestDagPath;
    uint plusFlips;
    uint minusFlips;
    ulong orderHash;
}

__gshared uint[MAX_V] gDfn;
__gshared uint[MAX_V] gLowDfn;
__gshared uint[MAX_V] gLowVert;
__gshared int[MAX_V] gParent;
__gshared uint[MAX_V] gPreorder;
__gshared uint[MAX_V] gEdgeIter;
__gshared uint[MAX_V] gDfsStack;

// Sign-tagged doubly-linked list L
__gshared int[MAX_V] gListPrev;
__gshared int[MAX_V] gListNext;
__gshared byte[MAX_V] gSign;
align(16) __gshared uint[MAX_V] gStNum;
align(16) __gshared uint[MAX_V] gDagDepth;
__gshared uint[MAX_V] gOrderSeq;

void insertBefore(ref int head, int anchor, int node) {
    int p = gListPrev[anchor];
    gListPrev[node] = p;
    gListNext[node] = anchor;
    gListPrev[anchor] = node;
    if (p >= 0) {
        gListNext[p] = node;
    } else {
        head = node;
    }
}

void insertAfter(ref int tail, int anchor, int node) {
    int n = gListNext[anchor];
    gListNext[node] = n;
    gListPrev[node] = anchor;
    gListNext[anchor] = node;
    if (n >= 0) {
        gListPrev[n] = node;
    } else {
        tail = node;
    }
}

StResult computeStNumbering(const CsrGraph* g) {
    uint n = g.numV;
    uint s = g.s;
    uint t = g.t;

    for (uint i = 0; i < n; i++) {
        gDfn[i] = 0;
        gLowDfn[i] = n + 1;
        gLowVert[i] = i;
        gParent[i] = -1;
        gEdgeIter[i] = g.offsets[i];
        gSign[i] = 0;
        gListPrev[i] = -1;
        gListNext[i] = -1;
        gStNum[i] = 0;
        gDagDepth[i] = 0;
    }

    // 1. Iterative DFS starting at t -> s (Even-Tarjan root edge (t, s))
    uint timer = 0;
    uint preCount = 0;

    gDfn[t] = ++timer;
    gLowDfn[t] = gDfn[t];
    gLowVert[t] = t;
    gPreorder[preCount++] = t;

    gDfn[s] = ++timer;
    gLowDfn[s] = gDfn[s];
    gLowVert[s] = s;
    gParent[s] = cast(int)t;
    gPreorder[preCount++] = s;

    uint stkTop = 0;
    gDfsStack[stkTop++] = s;

    while (stkTop > 0) {
        uint u = gDfsStack[stkTop - 1];
        uint idx = gEdgeIter[u];
        uint hi = g.offsets[u + 1];

        if (idx < hi) {
            gEdgeIter[u] = idx + 1;
            uint v = g.dst[idx];
            if (gDfn[v] == 0) {
                gDfn[v] = ++timer;
                gLowDfn[v] = gDfn[v];
                gLowVert[v] = v;
                gParent[v] = cast(int)u;
                gPreorder[preCount++] = v;
                gDfsStack[stkTop++] = v;
            } else if (cast(int)v != gParent[u]) {
                if (gDfn[v] < gLowDfn[u]) {
                    gLowDfn[u] = gDfn[v];
                    gLowVert[u] = v;
                }
            }
        } else {
            stkTop--;
            int p = gParent[u];
            if (p >= 0 && cast(uint)p != t) {
                if (gLowDfn[u] < gLowDfn[p]) {
                    gLowDfn[p] = gLowDfn[u];
                    gLowVert[p] = gLowVert[u];
                }
            }
        }
    }

    // 2. Initialize sign-tagged doubly-linked list L = [s, t]
    int head = cast(int)s;
    int tail = cast(int)t;
    gListNext[s] = cast(int)t;
    gListPrev[t] = cast(int)s;
    gSign[s] = -1;
    gSign[t] = 1;

    uint plusFlips = 0;
    uint minusFlips = 0;

    // 3. Tarjan (1986) streamlined linear-time ear insertion in DFS pre-order
    for (uint i = 2; i < preCount; i++) {
        uint v = gPreorder[i];
        int p = gParent[v];
        uint w = gLowVert[v];
        if (gSign[w] < 0) {
            insertBefore(head, p, cast(int)v);
            gSign[p] = 1;
            plusFlips++;
        } else {
            insertAfter(tail, p, cast(int)v);
            gSign[p] = -1;
            minusFlips++;
        }
    }

    // 4. Assign bipolar st-numbers 1..n along list L from s to t
    uint rank = 0;
    int cur = head;
    while (cur >= 0 && rank < n) {
        gOrderSeq[rank] = cast(uint)cur;
        gStNum[cur] = rank + 1;
        cur = gListNext[cur];
        rank++;
    }

    // 5. Verify bipolar st-orientation & compute longest path potential in bipolar DAG
    bool ok = (rank == n) && (gStNum[s] == 1) && (gStNum[t] == n);
    uint maxInDeg = 0;
    uint maxOutDeg = 0;
    uint maxDagPath = 0;

    for (uint idx = 0; idx < rank; idx++) {
        uint u = gOrderSeq[idx];
        uint su = gStNum[u];
        uint inD = 0;
        uint outD = 0;
        uint bestPrevDepth = 0;
        uint eLo = g.offsets[u];
        uint eHi = g.offsets[u + 1];

        for (uint e = eLo; e < eHi; e++) {
            uint v = g.dst[e];
            uint sv = gStNum[v];
            if (sv < su) {
                inD++;
                if (gDagDepth[v] + 1 > bestPrevDepth) {
                    bestPrevDepth = gDagDepth[v] + 1;
                }
            } else if (sv > su) {
                outD++;
            }
        }
        gDagDepth[u] = bestPrevDepth;
        if (bestPrevDepth > maxDagPath) maxDagPath = bestPrevDepth;
        if (inD > maxInDeg) maxInDeg = inD;
        if (outD > maxOutDeg) maxOutDeg = outD;

        if (u != s && inD == 0) ok = false;
        if (u != t && outD == 0) ok = false;
    }

    // 6. SIMD128 int4 vectorized signature over st-numbers & DAG depths
    int4 vHash = [cast(int)0x9e3779b9, cast(int)0x85ebca6b, cast(int)0xc2b2ae35, cast(int)0x27d4eb2f];
    int4 vMul  = [0x45d9f3b, 0x27d4eb2d, 0x165667b1, 0x9e3779b1];
    uint k = 0;
    for (; k + 4 <= n; k += 4) {
        int4 vSt = *cast(int4*)&gStNum[k];
        int4 vDep = *cast(int4*)&gDagDepth[k];
        int4 comb = (vSt << 12) ^ vDep;
        vHash = (vHash ^ comb) * vMul;
    }
    ulong oh = 14695981039346656037UL;
    for (int lane = 0; lane < 4; lane++) {
        oh = (oh ^ cast(ulong)cast(uint)vHash.array[lane]) * 1099511628211UL;
    }
    for (; k < n; k++) {
        oh = (oh ^ ((cast(ulong)gStNum[k] << 16) ^ cast(ulong)gDagDepth[k])) * 1099511628211UL;
    }

    StResult res;
    res.numV = n;
    res.valid = ok;
    res.maxInDeg = maxInDeg;
    res.maxOutDeg = maxOutDeg;
    res.longestDagPath = maxDagPath;
    res.plusFlips = plusFlips;
    res.minusFlips = minusFlips;
    res.orderHash = oh;
    return res;
}
