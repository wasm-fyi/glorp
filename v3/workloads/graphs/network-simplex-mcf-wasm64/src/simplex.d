module simplex;

import types;
import pricing;

@nogc nothrow:

/// Build the initial strongly feasible artificial spanning-tree basis rooted at `ws.root`.
void initBasis(ref SimplexWorkspace ws) {
    const int n = ws.numNodes;
    const int m = ws.numArcs;
    const int artStart = (m + 3) & ~3;
    const int root = n;
    ws.artStart = artStart;
    ws.root = root;
    ws.totalArcs = artStart + n;

    // Reset real arcs to LOWER (flow = 0)
    for (int e = 0; e < m; ++e) {
        ws.flow[e] = 0;
        ws.state[e] = STATE_LOWER;
    }

    // Artificial root node
    ws.parent[root] = -1;
    ws.pred[root] = -1;
    ws.predDir[root] = DIR_UP;
    ws.thread[root] = 0;
    ws.revThread[root] = n - 1;
    ws.succNum[root] = n + 1;
    ws.lastSucc[root] = n - 1;
    ws.depth[root] = 0;
    ws.pi[root] = 0;

    // Artificial arcs artStart .. artStart + N - 1 forming a star around root
    for (int u = 0; u < n; ++u) {
        int e = artStart + u;
        ws.lower[e] = 0;
        ws.cap[e] = INF_CAP;
        ws.cost[e] = ART_COST;
        ws.state[e] = STATE_TREE;

        int s = ws.supply[u];
        if (s >= 0) {
            // u -> root, flow = s, DIR_UP (strongly feasible even when s == 0)
            ws.source[e] = u;
            ws.target[e] = root;
            ws.flow[e] = s;
            ws.predDir[u] = DIR_UP;
            ws.pi[u] = -ART_COST;
        } else {
            // root -> u, flow = -s > 0, DIR_DOWN
            ws.source[e] = root;
            ws.target[e] = u;
            ws.flow[e] = -s;
            ws.predDir[u] = DIR_DOWN;
            ws.pi[u] = ART_COST;
        }

        ws.parent[u] = root;
        ws.pred[u] = e;
        ws.thread[u] = (u + 1 < n) ? (u + 1) : root;
        ws.revThread[u] = (u > 0) ? (u - 1) : root;
        ws.succNum[u] = 1;
        ws.lastSucc[u] = u;
        ws.depth[u] = 1;
    }

    initPricing(ws);
}

/// Find Lowest Common Ancestor (join node) of entering arc endpoints in O(cycle_length)
pragma(inline, true)
int findJoinNode(const ref SimplexWorkspace ws, int u, int v) {
    while (u != v) {
        if (ws.succNum[u] < ws.succNum[v]) {
            u = ws.parent[u];
        } else {
            v = ws.parent[v];
        }
    }
    return u;
}

/// Find the blocking leaving arc along the fundamental cycle using Cunningham's
/// strongly feasible tie-breaking rule (guaranteed finite termination, no cycling).
/// Returns:
///   0 => entering arc itself flips between LOWER and UPPER
///   1 => leaving arc is on `first -> join` side (`uOut` set)
///   2 => leaving arc is on `second -> join` side (`uOut` set)
int findLeavingArc(
    const ref SimplexWorkspace ws,
    int inArc,
    int join,
    out int first,
    out int second,
    out int delta,
    out int uOut
) {
    if (ws.state[inArc] == STATE_LOWER) {
        first = ws.target[inArc];
        second = ws.source[inArc];
    } else {
        first = ws.source[inArc];
        second = ws.target[inArc];
    }

    delta = ws.cap[inArc];
    int result = 0;
    uOut = -1;

    // Side 1: walk UP from `first` to `join` (along cycle flow direction).
    // Use `<=` so the LAST blocking arc along `join -> second -> first -> join` wins ties.
    int u = first;
    while (u != join) {
        int e = ws.pred[u];
        int d = (ws.predDir[u] == DIR_UP) ? (ws.cap[e] - ws.flow[e]) : ws.flow[e];
        if (d <= delta) {
            delta = d;
            uOut = u;
            result = 1;
        }
        u = ws.parent[u];
    }

    // Side 2: walk UP from `second` to `join` (opposite to cycle flow direction).
    // Use strict `<` so nodes closer to `second` win ties over nodes closer to `join`,
    // and Side 1 / entering arc win ties over Side 2.
    u = second;
    while (u != join) {
        int e = ws.pred[u];
        int d = (ws.predDir[u] == DIR_DOWN) ? (ws.cap[e] - ws.flow[e]) : ws.flow[e];
        if (d < delta) {
            delta = d;
            uOut = u;
            result = 2;
        }
        u = ws.parent[u];
    }

    return result;
}

/// Push `delta` units of flow around the fundamental cycle
void augmentCycle(
    ref SimplexWorkspace ws,
    int inArc,
    int first,
    int second,
    int join,
    int delta
) {
    if (delta == 0) return;

    int val = ws.state[inArc] * delta;
    ws.flow[inArc] += val;

    int u = first;
    while (u != join) {
        int e = ws.pred[u];
        ws.flow[e] += (ws.predDir[u] == DIR_UP) ? delta : -delta;
        u = ws.parent[u];
    }

    u = second;
    while (u != join) {
        int e = ws.pred[u];
        ws.flow[e] += (ws.predDir[u] == DIR_DOWN) ? delta : -delta;
        u = ws.parent[u];
    }
}

/// O(subtree) threaded spanning-tree basis pivot:
///   1. Unplug subtree rooted at `uOut` from global thread list & update ancestors up to `join`.
///   2. Re-root detached subtree from `uOut` to `uIn` by decomposing stem subtrees `S_0 .. S_k`
///      and concatenating `S_0 -> S_1 -> ... -> S_k`.
///   3. Splice re-rooted subtree `[uIn .. newLast]` right after `vIn`.
void updateTreeStructure(
    ref SimplexWorkspace ws,
    int inArc,
    int uIn,
    int vIn,
    int uOut,
    int join
) {
    const int oldParent = ws.parent[uOut];
    const int oldSucc = ws.succNum[uOut];
    const int oldLast = ws.lastSucc[uOut];

    // Step 1: Unplug [uOut .. oldLast] from global thread doubly-linked list
    const int before = ws.revThread[uOut];
    const int after = ws.thread[oldLast];
    ws.thread[before] = after;
    ws.revThread[after] = before;

    // Repair lastSucc on ancestors of uOut that pointed to oldLast
    int a = oldParent;
    while (a != -1 && ws.lastSucc[a] == oldLast) {
        ws.lastSucc[a] = before;
        a = ws.parent[a];
    }

    // Decrease succNum on path from oldParent up to join (exclusive)
    a = oldParent;
    while (a != join) {
        ws.succNum[a] -= oldSucc;
        a = ws.parent[a];
    }

    // Step 2: Re-root detached subtree [uOut .. oldLast] from uOut to uIn
    int newLast;
    if (uIn == uOut) {
        newLast = oldLast;
        ws.parent[uIn] = vIn;
        ws.pred[uIn] = inArc;
        ws.predDir[uIn] = (ws.source[inArc] == uIn) ? DIR_UP : DIR_DOWN;
    } else {
        // Isolate detached segment temporarily
        ws.revThread[uOut] = -1;
        ws.thread[oldLast] = -1;

        // Collect stem: stemNodes[0] = uIn, ..., stemNodes[k] = uOut
        int k = 0;
        int cur = uIn;
        while (true) {
            ws.stemNodes[k] = cur;
            ws.stemOldSucc[k] = ws.succNum[cur];
            ws.stemOldPred[k] = ws.pred[cur];
            ws.stemOldDir[k] = ws.predDir[cur];
            if (cur == uOut) break;
            cur = ws.parent[cur];
            k++;
        }

        // Unplug each stem child segment S_i from S_{i+1} (i = 0 .. k-1)
        for (int i = 0; i < k; ++i) {
            int si = ws.stemNodes[i];
            int tailI = ws.lastSucc[si];
            ws.stemTails[i] = tailI;

            int prevI = ws.revThread[si];
            int nextI = ws.thread[tailI];
            ws.thread[prevI] = nextI;
            if (nextI != -1) {
                ws.revThread[nextI] = prevI;
            }

            // Update lastSucc of upper stem nodes that shared tailI
            for (int j = i + 1; j <= k; ++j) {
                int sj = ws.stemNodes[j];
                if (ws.lastSucc[sj] == tailI) {
                    ws.lastSucc[sj] = prevI;
                } else {
                    break;
                }
            }
        }
        ws.stemTails[k] = ws.lastSucc[uOut];
        newLast = ws.stemTails[k];

        // Concatenate S_0 -> S_1 -> ... -> S_k
        for (int i = 0; i < k; ++i) {
            int tailI = ws.stemTails[i];
            int nextHead = ws.stemNodes[i + 1];
            ws.thread[tailI] = nextHead;
            ws.revThread[nextHead] = tailI;
        }

        // Update parent, pred, predDir, succNum, lastSucc along reversed stem
        for (int i = k; i >= 1; --i) {
            int si = ws.stemNodes[i];
            int prevS = ws.stemNodes[i - 1];
            ws.parent[si] = prevS;
            ws.pred[si] = ws.stemOldPred[i - 1];
            ws.predDir[si] = cast(byte)(-ws.stemOldDir[i - 1]);
            ws.succNum[si] = oldSucc - ws.stemOldSucc[i - 1];
            ws.lastSucc[si] = newLast;
        }
        ws.parent[uIn] = vIn;
        ws.pred[uIn] = inArc;
        ws.predDir[uIn] = (ws.source[inArc] == uIn) ? DIR_UP : DIR_DOWN;
        ws.succNum[uIn] = oldSucc;
        ws.lastSucc[uIn] = newLast;
    }

    // Step 3: Splice [uIn .. newLast] immediately after vIn in main thread list
    const int afterV = ws.thread[vIn];
    ws.thread[vIn] = uIn;
    ws.revThread[uIn] = vIn;
    ws.thread[newLast] = afterV;
    ws.revThread[afterV] = newLast;

    // If vIn was previously a leaf (lastSucc[vIn] == vIn), extend lastSucc up ancestors
    if (ws.lastSucc[vIn] == vIn) {
        a = vIn;
        while (a != -1 && ws.lastSucc[a] == vIn) {
            ws.lastSucc[a] = newLast;
            a = ws.parent[a];
        }
    }

    // Increase succNum on path from vIn up to join (exclusive)
    a = vIn;
    while (a != join) {
        ws.succNum[a] += oldSucc;
        a = ws.parent[a];
    }
}

/// Update node potentials `pi[]` and tree `depth[]` across the re-rooted subtree
/// in O(subtree size) using the threaded preorder traversal.
int updatePotentialAndDepth(ref SimplexWorkspace ws, int inArc, int uIn, int vIn) {
    int sigma;
    if (ws.source[inArc] == uIn) {
        sigma = ws.pi[vIn] - ws.cost[inArc] - ws.pi[uIn];
    } else {
        sigma = ws.pi[vIn] + ws.cost[inArc] - ws.pi[uIn];
    }

    int last = ws.lastSucc[uIn];
    int maxD = 0;
    int w = uIn;
    while (true) {
        ws.pi[w] += sigma;
        int d = ws.depth[ws.parent[w]] + 1;
        ws.depth[w] = d;
        if (d > maxD) maxD = d;
        if (w == last) break;
        w = ws.thread[w];
    }
    return maxD;
}

/// Verify primal feasibility, flow conservation, capacity bounds, and dual
/// complementary slackness optimality on every real & artificial arc.
bool verifyOptimality(ref SimplexWorkspace ws, out long totalCost, out int flowSum, out ulong flowHash) {
    const int n = ws.numNodes;
    const int m = ws.numArcs;

    // 1. All artificial arcs must carry zero flow
    for (int u = 0; u < n; ++u) {
        if (ws.flow[ws.artStart + u] != 0) {
            totalCost = 1001;
            flowSum = u;
            flowHash = cast(ulong)ws.flow[m + u];
            return false;
        }
        ws.nodeBalance[u] = ws.origSupply[u];
    }

    // 2. Check bounds, complementary slackness, flow conservation, and accumulate cost
    long costAcc = 0;
    int fSum = 0;
    ulong h = 14695981039346656037UL;

    for (int e = 0; e < m; ++e) {
        int f = ws.flow[e];
        int c = ws.cap[e];
        int st = ws.state[e];
        if (f < 0 || f > c) {
            totalCost = 1002; flowSum = e; flowHash = 0;
            return false;
        }
        int rc = ws.cost[e] + ws.pi[ws.source[e]] - ws.pi[ws.target[e]];
        if (st == STATE_LOWER) {
            if (f != 0 || rc < 0) { totalCost = 1003; flowSum = e; flowHash = 0; return false; }
        } else if (st == STATE_UPPER) {
            if (f != c || rc > 0) { totalCost = 1004; flowSum = e; flowHash = 0; return false; }
        } else {
            if (rc != 0) { totalCost = 1005; flowSum = e; flowHash = 0; return false; }
        }

        int actualFlow = f + ws.lower[e];
        ws.nodeBalance[ws.source[e]] -= actualFlow;
        ws.nodeBalance[ws.target[e]] += actualFlow;
        costAcc += cast(long)actualFlow * cast(long)ws.cost[e];
        fSum += actualFlow;
        h = fnv1a64(h, (cast(ulong)cast(uint)actualFlow << 32) ^ cast(ulong)cast(uint)(e + 1));
    }

    // 3. Flow conservation at every node
    for (int u = 0; u < n; ++u) {
        if (ws.nodeBalance[u] != 0) {
            totalCost = 1006; flowSum = u; flowHash = 0;
            return false;
        }
    }

    totalCost = costAcc;
    flowSum = fSum;
    flowHash = h;
    return true;
}

/// Run the full Primal Network Simplex algorithm to optimality
SolveStats solveNetworkSimplex(ref SimplexWorkspace ws) {
    SolveStats stats;
    stats.status = SolveStatus.OPTIMAL;
    stats.fixedCost = ws.fixedCost;

    initBasis(ws);

    enum int MAX_PIVOTS = 500_000;
    int pivots = 0;
    int degen = 0;
    int flips = 0;
    int scans = 0;
    int maxDepth = 1;

    while (pivots < MAX_PIVOTS) {
        int inArc = findEnteringArc(ws, scans);
        if (inArc < 0) break;

        int join = findJoinNode(ws, ws.source[inArc], ws.target[inArc]);
        int first, second, delta, uOut;
        int res = findLeavingArc(ws, inArc, join, first, second, delta, uOut);

        if (delta == 0) degen++;
        augmentCycle(ws, inArc, first, second, join, delta);

        if (res == 0) {
            // Entering arc saturates and flips state without changing spanning tree
            ws.state[inArc] = -ws.state[inArc];
            flips++;
        } else {
            int outArc = ws.pred[uOut];
            int uIn = (res == 1) ? first : second;
            int vIn = (res == 1) ? second : first;

            ws.state[inArc] = STATE_TREE;
            ws.state[outArc] = (ws.flow[outArc] == 0) ? STATE_LOWER : STATE_UPPER;

            updateTreeStructure(ws, inArc, uIn, vIn, uOut, join);
            int d = updatePotentialAndDepth(ws, inArc, uIn, vIn);
            if (d > maxDepth) maxDepth = d;
        }

        pivots++;
    }

    stats.pivots = pivots;
    stats.degeneratePivots = degen;
    stats.flips = flips;
    stats.pricingScans = scans;
    stats.maxDepth = maxDepth;

    if (pivots >= MAX_PIVOTS) {
        stats.status = SolveStatus.ITER_LIMIT;
        return stats;
    }

    long totalCost;
    int flowSum;
    ulong flowHash;
    if (!verifyOptimality(ws, totalCost, flowSum, flowHash)) {
        stats.status = SolveStatus.VERIFY_FAILED;
        stats.totalCost = totalCost;
        return stats;
    }

    stats.totalCost = totalCost;
    stats.totalFlowSum = flowSum;
    stats.flowHash = flowHash;
    return stats;
}
