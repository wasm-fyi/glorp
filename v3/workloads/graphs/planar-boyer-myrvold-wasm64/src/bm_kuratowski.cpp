#include "bm_kuratowski.hpp"
#include "bm_embed.hpp"

namespace bm {

namespace {

struct EdgeMarkSet {
    const SimpleGraph *g;
    uint8_t *marked; // length g->m

    void init(const SimpleGraph *graph) {
        g = graph;
        marked = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(g->m > 0 ? g->m : 1), sizeof(uint8_t)));
    }

    void destroy() {
        glorp_free(marked);
        marked = nullptr;
    }

    void markOrigEdge(int32_t uOrig, int32_t vOrig) {
        if (uOrig < 0 || vOrig < 0 || uOrig == vOrig) return;
        for (int32_t e = g->xadj[uOrig]; e < g->xadj[uOrig + 1]; e++) {
            if (g->adj[e] == vOrig) {
                marked[g->edgeId[e]] = 1;
                return;
            }
        }
    }

    void markDfiEdge(const BoyerMyrvoldState &st, int32_t uDfi, int32_t vDfi) {
        int32_t ru = st.realVertex(uDfi);
        int32_t rv = st.realVertex(vDfi);
        if (ru < 0 || rv < 0 || ru == rv) return;
        markOrigEdge(st.dfiToOrig[ru], st.dfiToOrig[rv]);
    }
};

// Tests whether the subgraph induced by `edgeIds[0..count-1]` is planar (compresses vertex IDs).
bool isEdgeSubsetPlanar(const SimpleGraph &g, const int32_t *edgeIds, int32_t count, int32_t *vMap) {
    if (count < 9) return true;
    int32_t subN = 0;
    for (int32_t i = 0; i < count; i++) {
        Edge e = g.edges[edgeIds[i]];
        if (vMap[e.u] == -1) vMap[e.u] = subN++;
        if (vMap[e.v] == -1) vMap[e.v] = subN++;
    }

    Edge *subEdges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(count) * sizeof(Edge)));
    for (int32_t i = 0; i < count; i++) {
        Edge e = g.edges[edgeIds[i]];
        subEdges[i] = Edge{vMap[e.u], vMap[e.v]};
    }

    // Reset vMap entries touched
    for (int32_t i = 0; i < count; i++) {
        Edge e = g.edges[edgeIds[i]];
        vMap[e.u] = -1;
        vMap[e.v] = -1;
    }

    SimpleGraph sub;
    sub.init(subN, subEdges, count);
    glorp_free(subEdges);

    bool planar = isGraphPlanar(sub);
    sub.destroy();
    return planar;
}

// Suppresses all degree-2 paths of an edge subset into meta-edges (chains of original edges),
// runs exact edge-deletion minimization on the compact meta-graph, and writes minimal edge list.
int32_t minimizeViaMetaPaths(const SimpleGraph &g, const int32_t *inEdges, int32_t inCount, int32_t *outEdges) {
    int32_t n = g.n;
    // Build adjacency list of the candidate subgraph
    int32_t *deg = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(int32_t)));
    for (int32_t i = 0; i < inCount; i++) {
        Edge e = g.edges[inEdges[i]];
        deg[e.u]++;
        deg[e.v]++;
    }

    int32_t *xadj = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n + 1), sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) xadj[i + 1] = xadj[i] + deg[i];
    int32_t *cur = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) cur[i] = xadj[i];

    int32_t *adjV = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * inCount) * sizeof(int32_t)));
    int32_t *adjE = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * inCount) * sizeof(int32_t)));
    for (int32_t i = 0; i < inCount; i++) {
        Edge e = g.edges[inEdges[i]];
        int32_t pu = cur[e.u]++;
        adjV[pu] = e.v;
        adjE[pu] = i; // local index in inEdges
        int32_t pv = cur[e.v]++;
        adjV[pv] = e.u;
        adjE[pv] = i;
    }
    glorp_free(cur);

    // Decompose into maximal degree-2 paths between vertices with deg != 2
    uint8_t *usedLocal = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(inCount), sizeof(uint8_t)));
    int32_t *pathStart = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(inCount + 1) * sizeof(int32_t)));
    int32_t *pathEdges = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(inCount) * sizeof(int32_t)));
    Edge *metaEndpts = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(inCount) * sizeof(Edge)));
    int32_t numPaths = 0;
    int32_t flatPos = 0;

    for (int32_t u = 0; u < n; u++) {
        if (deg[u] == 0 || deg[u] == 2) continue;
        for (int32_t ei = xadj[u]; ei < xadj[u + 1]; ei++) {
            int32_t loc = adjE[ei];
            if (usedLocal[loc]) continue;

            pathStart[numPaths] = flatPos;
            usedLocal[loc] = 1;
            pathEdges[flatPos++] = inEdges[loc];

            int32_t prev = u;
            int32_t curr = adjV[ei];
            while (deg[curr] == 2) {
                int32_t nextV = -1;
                int32_t nextLoc = -1;
                for (int32_t k = xadj[curr]; k < xadj[curr + 1]; k++) {
                    if (!usedLocal[adjE[k]]) {
                        nextV = adjV[k];
                        nextLoc = adjE[k];
                        break;
                    }
                }
                if (nextLoc < 0) break;
                usedLocal[nextLoc] = 1;
                pathEdges[flatPos++] = inEdges[nextLoc];
                prev = curr;
                curr = nextV;
            }
            (void)prev;
            metaEndpts[numPaths] = Edge{u, curr};
            numPaths++;
        }
    }
    pathStart[numPaths] = flatPos;

    glorp_free(usedLocal);
    glorp_free(adjE);
    glorp_free(adjV);
    glorp_free(xadj);
    glorp_free(deg);

    // Active meta-paths list: minimize via divide-and-conquer / single-edge deletion
    int32_t *active = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(numPaths > 0 ? numPaths : 1) * sizeof(int32_t)));
    for (int32_t i = 0; i < numPaths; i++) active[i] = i;
    int32_t activeCount = numPaths;

    int32_t *vMap = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) vMap[i] = -1;
    int32_t *testEdges = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(inCount) * sizeof(int32_t)));

    // Helper lambda to test planarity of a subset of meta-paths (via original edge expansion so
    // parallel meta-paths between the same branch pair remain simple graphs with intermediate vertices!).
    auto testMetaSubset = [&](const int32_t *pList, int32_t pCnt) -> bool {
        int32_t te = 0;
        for (int32_t i = 0; i < pCnt; i++) {
            int32_t p = pList[i];
            for (int32_t k = pathStart[p]; k < pathStart[p + 1]; k++) {
                testEdges[te++] = pathEdges[k];
            }
        }
        return isEdgeSubsetPlanar(g, testEdges, te, vMap);
    };

    // QuickXplain-style block pruning when activeCount is large (> 24), then exact 1-by-1 deletion
    int32_t *cand = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(numPaths > 0 ? numPaths : 1) * sizeof(int32_t)));
    int32_t blockSize = activeCount / 4;
    while (blockSize >= 4 && activeCount > 20) {
        int32_t i = 0;
        while (i < activeCount) {
            int32_t end = i + blockSize;
            if (end > activeCount) end = activeCount;
            int32_t cc = 0;
            for (int32_t j = 0; j < i; j++) cand[cc++] = active[j];
            for (int32_t j = end; j < activeCount; j++) cand[cc++] = active[j];
            if (!testMetaSubset(cand, cc)) {
                for (int32_t j = 0; j < cc; j++) active[j] = cand[j];
                activeCount = cc;
            } else {
                i = end;
            }
        }
        blockSize >>= 1;
    }

    // Exact 1-by-1 meta-path deletion until every remaining meta-path is essential
    for (int32_t i = activeCount - 1; i >= 0; i--) {
        int32_t cc = 0;
        for (int32_t j = 0; j < activeCount; j++) {
            if (j != i) cand[cc++] = active[j];
        }
        if (!testMetaSubset(cand, cc)) {
            for (int32_t j = 0; j < cc; j++) active[j] = cand[j];
            activeCount = cc;
        }
    }

    // Emit surviving original edges
    int32_t outCount = 0;
    for (int32_t i = 0; i < activeCount; i++) {
        int32_t p = active[i];
        for (int32_t k = pathStart[p]; k < pathStart[p + 1]; k++) {
            outEdges[outCount++] = pathEdges[k];
        }
    }

    glorp_free(cand);
    glorp_free(testEdges);
    glorp_free(vMap);
    glorp_free(active);
    glorp_free(metaEndpts);
    glorp_free(pathEdges);
    glorp_free(pathStart);
    return outCount;
}

// Marks an externally-active path from vertex `s` (in DFI) to an ancestor `< v`, returning ancestor DFI.
int32_t markExternalPathToAncestor(const BoyerMyrvoldState &st, EdgeMarkSet &ems, int32_t s, int32_t v) {
    if (st.leastAncestor[s] < v) {
        ems.markDfiEdge(st, s, st.leastAncestor[s]);
        return st.leastAncestor[s];
    }
    int32_t cur = s;
    while (st.leastAncestor[cur] >= v) {
        int32_t nextChild = -1;
        int32_t bestLp = cur;
        for (int32_t c = st.sepHead[cur]; c != -1; c = st.sepNext[c]) {
            if (st.lowpoint[c] < bestLp) {
                bestLp = st.lowpoint[c];
                nextChild = c;
            }
        }
        if (nextChild < 0) {
            // Also check all DFS children of cur (in case child was already merged into cur's bicomp)
            for (int32_t u = cur + 1; u < st.n; u++) {
                if (st.dfsParent[u] == cur && st.lowpoint[u] < bestLp) {
                    bestLp = st.lowpoint[u];
                    nextChild = u;
                }
            }
        }
        if (nextChild < 0) return -1;
        ems.markDfiEdge(st, cur, nextChild);
        cur = nextChild;
    }
    ems.markDfiEdge(st, cur, st.leastAncestor[cur]);
    return st.leastAncestor[cur];
}

// Marks a pertinent path from vertex `w` down into its pertinent subtree to a vertex with back edge to `v`.
bool markPertinentPathToV(const BoyerMyrvoldState &st, EdgeMarkSet &ems, int32_t w, int32_t v) {
    int32_t cur = w;
    int32_t guard = 0;
    while (cur != -1 && guard++ < st.n) {
        if (st.backedgeFlag[cur] == v) {
            ems.markDfiEdge(st, cur, v);
            return true;
        }
        if (st.pertHead[cur] == -1) break;
        int32_t c = st.pertHead[cur];
        ems.markDfiEdge(st, cur, c);
        // Walk inside c's bicomp/subtree toward a vertex with backedgeFlag == v or pertHead != -1
        int32_t r = st.n + c;
        int32_t nextNode = -1;
        // BFS over DFS descendants starting at c
        int32_t *q = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(st.n) * sizeof(int32_t)));
        int32_t *par = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(st.n) * sizeof(int32_t)));
        for (int32_t i = 0; i < st.n; i++) par[i] = -2;
        int32_t qh = 0, qt = 0;
        q[qt++] = c;
        par[c] = -1;
        int32_t found = -1;
        while (qh < qt && found < 0) {
            int32_t u = q[qh++];
            if (st.backedgeFlag[u] == v) {
                found = u;
                break;
            }
            int32_t arc = st.adjHead0[u];
            int32_t prev = -1;
            while (arc != -1) {
                int32_t nb = st.arcs[arc].target;
                if (nb < st.n && par[nb] == -2) {
                    par[nb] = u;
                    q[qt++] = nb;
                }
                int32_t nxt = (st.arcs[arc].link[0] == prev) ? st.arcs[arc].link[1] : st.arcs[arc].link[0];
                prev = arc;
                arc = nxt;
            }
            for (int32_t pc = st.pertHead[u]; pc != -1; pc = st.pertNext[pc]) {
                if (par[pc] == -2) {
                    par[pc] = u;
                    q[qt++] = pc;
                }
            }
        }
        (void)r;
        if (found >= 0) {
            ems.markDfiEdge(st, found, v);
            int32_t t = found;
            while (par[t] != -1) {
                ems.markDfiEdge(st, t, par[t]);
                t = par[t];
            }
            glorp_free(par);
            glorp_free(q);
            return true;
        }
        glorp_free(par);
        glorp_free(q);
        cur = nextNode;
    }
    return false;
}

// Marks all edges currently embedded in bicomp rooted at `R` via BFS over `adjHead0`.
void markBicompEdges(const BoyerMyrvoldState &st, EdgeMarkSet &ems, int32_t R) {
    int32_t n2 = 2 * st.n;
    int32_t *q = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n2) * sizeof(int32_t)));
    uint8_t *vis = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(n2), sizeof(uint8_t)));
    int32_t qh = 0, qt = 0;
    q[qt++] = R;
    vis[R] = 1;

    while (qh < qt) {
        int32_t u = q[qh++];
        int32_t arc = st.adjHead0[u];
        int32_t prev = -1;
        while (arc != -1) {
            int32_t nb = st.arcs[arc].target;
            ems.markDfiEdge(st, u, nb);
            if (!vis[nb]) {
                vis[nb] = 1;
                q[qt++] = nb;
            }
            int32_t nxt = (st.arcs[arc].link[0] == prev) ? st.arcs[arc].link[1] : st.arcs[arc].link[0];
            prev = arc;
            arc = nxt;
        }
    }
    glorp_free(vis);
    glorp_free(q);
}

// Classifies an edge-minimal non-planar subgraph as exact K_5 or K_{3,3}.
KuratowskiType classifyKuratowski(const SimpleGraph &g, const int32_t *edgeIds, int32_t count) {
    int32_t n = g.n;
    int32_t *deg = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(int32_t)));
    for (int32_t i = 0; i < count; i++) {
        Edge e = g.edges[edgeIds[i]];
        deg[e.u]++;
        deg[e.v]++;
    }
    int32_t branch3 = 0, branch4 = 0, bad = 0;
    for (int32_t i = 0; i < n; i++) {
        if (deg[i] == 0 || deg[i] == 2) continue;
        if (deg[i] == 3) branch3++;
        else if (deg[i] == 4) branch4++;
        else bad++;
    }
    glorp_free(deg);
    if (bad == 0 && branch4 == 5 && branch3 == 0) return KuratowskiType::K5;
    if (bad == 0 && branch3 == 6 && branch4 == 0) return KuratowskiType::K33;
    return KuratowskiType::None;
}

} // namespace

bool extractKuratowski(const SimpleGraph &g, const BoyerMyrvoldState &state, KuratowskiWitness &out) {
    out.destroy();

    int32_t n = g.n;
    int32_t m = g.m;
    int32_t *candEdges = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m > 0 ? m : 1) * sizeof(int32_t)));
    int32_t candCount = 0;

    int32_t *vMap = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) vMap[i] = -1;

    // Step 1: Isolate Boyer-Myrvold obstruction bicomp + external/pertinent/ancestor paths.
    if (state.obstruction.valid && state.obstruction.bicompRoot >= state.n) {
        EdgeMarkSet ems;
        ems.init(&g);

        int32_t v = state.obstruction.failingV;
        int32_t R = state.obstruction.bicompRoot;
        int32_t stopX = state.obstruction.stopX;
        int32_t stopY = state.obstruction.stopY;

        // 1a. Mark the entire failing bicomp B rooted at R (contains C_ext, P_xy, P_Rz).
        markBicompEdges(state, ems, R);

        // 1b. Mark external paths from stopX and stopY to ancestors < v.
        int32_t minAnc = v;
        if (stopX >= 0 && stopX < state.n) {
            int32_t ax = markExternalPathToAncestor(state, ems, stopX, v);
            if (ax >= 0 && ax < minAnc) minAnc = ax;
        }
        if (stopY >= 0 && stopY < state.n) {
            int32_t ay = markExternalPathToAncestor(state, ems, stopY, v);
            if (ay >= 0 && ay < minAnc) minAnc = ay;
        }

        // 1c. Mark DFS ancestor spine from minAnc down to rootV (covers v and Case A bicomp root).
        int32_t rootV = state.realVertex(R);
        for (int32_t cur = rootV; cur != -1 && cur > minAnc; cur = state.dfsParent[cur]) {
            if (state.dfsParent[cur] != -1) {
                ems.markDfiEdge(state, cur, state.dfsParent[cur]);
            }
        }
        for (int32_t cur = v; cur != -1 && cur > minAnc; cur = state.dfsParent[cur]) {
            if (state.dfsParent[cur] != -1) {
                ems.markDfiEdge(state, cur, state.dfsParent[cur]);
            }
        }

        // 1d. Walk external face of R to find pertinent vertices between stopX and stopY, and mark P_w!
        if (state.extLink0[R] != -1) {
            int32_t prev = R;
            int32_t cur = state.extLink0[R];
            int32_t guard = 0;
            bool inLower = false;
            while (cur != R && guard++ < state.n + 2) {
                if (cur == stopX || cur == stopY) {
                    inLower = !inLower;
                } else if (inLower && cur < state.n && state.isPertinent(cur, v)) {
                    markPertinentPathToV(state, ems, cur, v);
                    if (state.isExternallyActive(cur, v)) {
                        int32_t aw = markExternalPathToAncestor(state, ems, cur, v);
                        if (aw >= 0 && aw < minAnc) {
                            for (int32_t t = minAnc; t != -1 && t > aw; t = state.dfsParent[t]) {
                                if (state.dfsParent[t] != -1) ems.markDfiEdge(state, t, state.dfsParent[t]);
                            }
                            minAnc = aw;
                        }
                    }
                    break;
                }
                int32_t l0 = state.extLink0[cur];
                int32_t l1 = state.extLink1[cur];
                int32_t next = (l0 == prev && l1 != prev) ? l1 : l0;
                prev = cur;
                cur = next;
            }
        }

        // Also include direct unembedded back edge (v, unembeddedW) + DFS path to rootV if recorded
        if (state.obstruction.unembeddedW >= 0) {
            int32_t uw = state.obstruction.unembeddedW;
            ems.markDfiEdge(state, v, uw);
            for (int32_t cur = uw; cur != -1 && cur > rootV; cur = state.dfsParent[cur]) {
                if (state.dfsParent[cur] != -1) {
                    ems.markDfiEdge(state, cur, state.dfsParent[cur]);
                }
            }
        }

        for (int32_t i = 0; i < m; i++) {
            if (ems.marked[i]) candEdges[candCount++] = i;
        }
        ems.destroy();

        // Check if isolated obstruction is non-planar; if not, expand to all active edges used by BM.
        if (isEdgeSubsetPlanar(g, candEdges, candCount, vMap)) {
            candCount = 0;
        }
    }

    // Fallback to Boyer-Myrvold's O(V) active edge set (<= 3n-5 edges) if obstruction needed extra chord.
    if (candCount == 0) {
        int32_t cap = state.usedEdges;
        for (int32_t i = 0; i < cap; i++) candEdges[candCount++] = i;
    }

    // Step 2: Reduce candidate edge set to an exact edge-minimal Kuratowski subdivision.
    // First apply fast block pruning directly on candEdges if candCount > 64.
    int32_t *tmp = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m > 0 ? m : 1) * sizeof(int32_t)));
    int32_t block = candCount / 4;
    while (block >= 8 && candCount > 48) {
        int32_t i = 0;
        while (i < candCount) {
            int32_t end = i + block;
            if (end > candCount) end = candCount;
            int32_t cc = 0;
            for (int32_t j = 0; j < i; j++) tmp[cc++] = candEdges[j];
            for (int32_t j = end; j < candCount; j++) tmp[cc++] = candEdges[j];
            if (!isEdgeSubsetPlanar(g, tmp, cc, vMap)) {
                for (int32_t j = 0; j < cc; j++) candEdges[j] = tmp[j];
                candCount = cc;
            } else {
                i = end;
            }
        }
        block >>= 1;
    }
    glorp_free(vMap);

    // Contract degree-2 chains and reduce to exact minimal Kuratowski witness (2 passes handles
    // any degree-2 vertices exposed by deletions in pass 1).
    int32_t minCount = minimizeViaMetaPaths(g, candEdges, candCount, tmp);
    int32_t finalCount = minimizeViaMetaPaths(g, tmp, minCount, candEdges);

    glorp_free(tmp);

    KuratowskiType kt = classifyKuratowski(g, candEdges, finalCount);
    if (kt == KuratowskiType::None) {
        glorp_free(candEdges);
        return false;
    }

    out.type = kt;
    out.numEdges = finalCount;
    out.edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(finalCount) * sizeof(Edge)));
    for (int32_t i = 0; i < finalCount; i++) {
        out.edges[i] = g.edges[candEdges[i]];
    }
    glorp_free(candEdges);
    return true;
}

} // namespace bm
