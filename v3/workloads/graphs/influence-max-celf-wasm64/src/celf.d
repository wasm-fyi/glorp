module celf;

import graph;

extern(C) @nogc nothrow:

struct CelfEntry {
    uint node;
    uint mg1;
    uint prevBest;
    uint mg2;
    uint flag;
}

struct CelfResult {
    uint k;
    uint[32] seeds;
    uint[32] marginalSpreads; // scaled by 64 (sum over 64 MC realizations)
    uint totalSpread;         // scaled by 64
    uint evaluations;
    uint heapPops;
}

struct CelfWorkspace {
    ulong[MAX_N] baseReached;
    ulong[MAX_N] curReached;
    ulong[MAX_N] bestPlusReached;
    uint[MAX_N * 4] queue;
    ubyte[MAX_N] inQueue;
    CelfEntry[MAX_N] heap;
    uint heapSize;
}

private bool entryHigher(ref const CelfEntry a, ref const CelfEntry b) {
    if (a.mg1 != b.mg1) return a.mg1 > b.mg1;
    return a.node < b.node;
}

private void heapSiftUp(CelfEntry* h, uint idx) {
    while (idx > 0) {
        uint parent = (idx - 1) >> 1;
        if (entryHigher(h[idx], h[parent])) {
            CelfEntry tmp = h[idx];
            h[idx] = h[parent];
            h[parent] = tmp;
            idx = parent;
        } else {
            break;
        }
    }
}

private void heapSiftDown(CelfEntry* h, uint size, uint idx) {
    while (true) {
        uint left = (idx << 1) + 1;
        if (left >= size) break;
        uint best = left;
        uint right = left + 1;
        if (right < size && entryHigher(h[right], h[left])) {
            best = right;
        }
        if (entryHigher(h[best], h[idx])) {
            CelfEntry tmp = h[idx];
            h[idx] = h[best];
            h[best] = tmp;
            idx = best;
        } else {
            break;
        }
    }
}

private void heapPush(ref CelfWorkspace ws, CelfEntry e) {
    uint idx = ws.heapSize++;
    ws.heap[idx] = e;
    heapSiftUp(ws.heap.ptr, idx);
}

private CelfEntry heapPop(ref CelfWorkspace ws) {
    CelfEntry top = ws.heap[0];
    ws.heapSize--;
    if (ws.heapSize > 0) {
        ws.heap[0] = ws.heap[ws.heapSize];
        heapSiftDown(ws.heap.ptr, ws.heapSize, 0);
    }
    return top;
}

/// Bit-parallel Independent Cascade BFS starting from an existing reached state + one new seed node.
/// Returns marginal gain (in units of 1/64 expected spread) over `baseState`.
uint marginalSpreadAdd(ref const Graph g, const ulong* baseState, uint extraNode, ref CelfWorkspace ws) {
    uint n = g.n;
    uint head = 0;
    uint tail = 0;

    for (uint i = 0; i < n; i++) {
        ws.curReached[i] = baseState[i];
        ws.inQueue[i] = 0;
    }

    ulong delta = ~ws.curReached[extraNode];
    if (delta == 0) return 0;

    ws.curReached[extraNode] = ~0UL;
    uint gain = popcount64(delta);
    ws.queue[tail++] = extraNode;
    ws.inQueue[extraNode] = 1;

    while (head < tail) {
        uint u = ws.queue[head++];
        ws.inQueue[u] = 0;
        ulong uMask = ws.curReached[u];

        uint start = g.rowPtr[u];
        uint end = g.rowPtr[u + 1];
        for (uint e = start; e < end; e++) {
            uint v = g.colIdx[e];
            ulong newly = uMask & g.activeMask[e] & ~ws.curReached[v];
            if (newly != 0) {
                ws.curReached[v] |= newly;
                gain += popcount64(newly);
                if (ws.inQueue[v] == 0) {
                    ws.queue[tail++] = v;
                    ws.inQueue[v] = 1;
                }
            }
        }
    }
    return gain;
}

private void applySeedToState(ref const Graph g, ulong* state, uint seedNode, ref CelfWorkspace ws) {
    marginalSpreadAdd(g, state, seedNode, ws);
    for (uint i = 0; i < g.n; i++) {
        state[i] = ws.curReached[i];
    }
}

/// Leskovec CELF++ (Goyal, Lu, Lakshmanan 2011) lazy submodular maximization
CelfResult runCelfPlusPlus(ref const Graph g, uint k, ref CelfWorkspace ws) {
    CelfResult res;
    if (k > 32) k = 32;
    if (k > g.n) k = g.n;
    res.k = k;
    res.totalSpread = 0;
    res.evaluations = 0;
    res.heapPops = 0;

    for (uint i = 0; i < g.n; i++) {
        ws.baseReached[i] = 0;
        ws.bestPlusReached[i] = 0;
    }
    ws.heapSize = 0;

    // Pass 1: evaluate marginal gain of every singleton {u}, tracking cur_best for CELF++ lookahead
    uint curBest = 0;
    uint curBestMg = 0;

    for (uint u = 0; u < g.n; u++) {
        uint mg1 = marginalSpreadAdd(g, ws.baseReached.ptr, u, ws);
        res.evaluations++;
        uint prevBest = u;
        uint mg2 = 0;

        if (u > 0) {
            prevBest = curBest;
            mg2 = marginalSpreadAdd(g, ws.bestPlusReached.ptr, u, ws);
            res.evaluations++;
        }

        if (u == 0 || mg1 > curBestMg || (mg1 == curBestMg && u < curBest)) {
            curBest = u;
            curBestMg = mg1;
            for (uint i = 0; i < g.n; i++) {
                ws.bestPlusReached[i] = ws.curReached[i];
            }
        }

        CelfEntry ent;
        ent.node = u;
        ent.mg1 = mg1;
        ent.prevBest = prevBest;
        ent.mg2 = mg2;
        ent.flag = 0;
        heapPush(ws, ent);
    }

    if (k == 0) return res;

    // Select first seed directly from top of heap
    CelfEntry first = heapPop(ws);
    res.heapPops++;
    res.seeds[0] = first.node;
    res.marginalSpreads[0] = first.mg1;
    res.totalSpread += first.mg1;
    applySeedToState(g, ws.baseReached.ptr, first.node, ws);

    uint lastSeed = first.node;
    uint selectedCount = 1;

    while (selectedCount < k && ws.heapSize > 0) {
        curBest = uint.max;
        curBestMg = 0;

        while (ws.heapSize > 0) {
            CelfEntry u = heapPop(ws);
            res.heapPops++;

            if (u.flag == selectedCount) {
                res.seeds[selectedCount] = u.node;
                res.marginalSpreads[selectedCount] = u.mg1;
                res.totalSpread += u.mg1;
                applySeedToState(g, ws.baseReached.ptr, u.node, ws);
                lastSeed = u.node;
                selectedCount++;
                break;
            } else if (u.prevBest == lastSeed && u.flag == selectedCount - 1) {
                // CELF++ fast path: reuse precomputed mg2 without re-running MC cascade!
                u.mg1 = u.mg2;
                u.flag = selectedCount;
                if (curBest == uint.max || u.mg1 > curBestMg || (u.mg1 == curBestMg && u.node < curBest)) {
                    curBest = u.node;
                    curBestMg = u.mg1;
                    applySeedToState(g, ws.bestPlusReached.ptr, u.node, ws);
                    // Wait: bestPlusReached must be baseReached + curBest!
                    // Recompute baseReached + curBest cleanly
                    for (uint i = 0; i < g.n; i++) {
                        ws.bestPlusReached[i] = ws.baseReached[i];
                    }
                    applySeedToState(g, ws.bestPlusReached.ptr, curBest, ws);
                }
                heapPush(ws, u);
            } else {
                uint mg1 = marginalSpreadAdd(g, ws.baseReached.ptr, u.node, ws);
                res.evaluations++;
                u.mg1 = mg1;
                u.flag = selectedCount;

                if (curBest == uint.max) {
                    curBest = u.node;
                    curBestMg = mg1;
                    u.prevBest = u.node;
                    u.mg2 = 0;
                    for (uint i = 0; i < g.n; i++) {
                        ws.bestPlusReached[i] = ws.curReached[i];
                    }
                } else {
                    u.prevBest = curBest;
                    u.mg2 = marginalSpreadAdd(g, ws.bestPlusReached.ptr, u.node, ws);
                    res.evaluations++;
                    if (mg1 > curBestMg || (mg1 == curBestMg && u.node < curBest)) {
                        curBest = u.node;
                        curBestMg = mg1;
                        // Update bestPlusReached = baseReached + new curBest
                        marginalSpreadAdd(g, ws.baseReached.ptr, curBest, ws);
                        for (uint i = 0; i < g.n; i++) {
                            ws.bestPlusReached[i] = ws.curReached[i];
                        }
                    }
                }
                heapPush(ws, u);
            }
        }
    }

    res.k = selectedCount;
    return res;
}

/// Exact unpruned greedy baseline for verification on small graphs
CelfResult runNaiveGreedy(ref const Graph g, uint k, ref CelfWorkspace ws) {
    CelfResult res;
    if (k > 32) k = 32;
    if (k > g.n) k = g.n;
    res.k = k;
    res.totalSpread = 0;
    res.evaluations = 0;
    res.heapPops = 0;

    ubyte[MAX_N] chosen;
    for (uint i = 0; i < g.n; i++) {
        ws.baseReached[i] = 0;
        chosen[i] = 0;
    }

    for (uint step = 0; step < k; step++) {
        uint bestNode = uint.max;
        uint bestGain = 0;
        for (uint u = 0; u < g.n; u++) {
            if (chosen[u] != 0) continue;
            uint gain = marginalSpreadAdd(g, ws.baseReached.ptr, u, ws);
            res.evaluations++;
            if (bestNode == uint.max || gain > bestGain) {
                bestGain = gain;
                bestNode = u;
            }
        }
        chosen[bestNode] = 1;
        res.seeds[step] = bestNode;
        res.marginalSpreads[step] = bestGain;
        res.totalSpread += bestGain;
        applySeedToState(g, ws.baseReached.ptr, bestNode, ws);
    }
    return res;
}
