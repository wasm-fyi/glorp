#include "bm_graph.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace bm {

void SimpleGraph::init(int32_t numVertices, const Edge *edgeList, int32_t numEdges) {
    n = numVertices;
    m = numEdges;
    edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(m > 0 ? m : 1) * sizeof(Edge)));
    xadj = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n + 1), sizeof(int32_t)));
    adj = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m > 0 ? 2 * m : 1) * sizeof(int32_t)));
    edgeId = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m > 0 ? 2 * m : 1) * sizeof(int32_t)));

    for (int32_t i = 0; i < m; i++) {
        edges[i] = edgeList[i];
        xadj[edgeList[i].u + 1]++;
        xadj[edgeList[i].v + 1]++;
    }
    for (int32_t i = 0; i < n; i++) {
        xadj[i + 1] += xadj[i];
    }
    int32_t *cur = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) cur[i] = xadj[i];

    for (int32_t i = 0; i < m; i++) {
        int32_t u = edges[i].u;
        int32_t v = edges[i].v;
        int32_t pu = cur[u]++;
        adj[pu] = v;
        edgeId[pu] = i;
        int32_t pv = cur[v]++;
        adj[pv] = u;
        edgeId[pv] = i;
    }
    glorp_free(cur);
}

void SimpleGraph::destroy() {
    glorp_free(edges);
    glorp_free(xadj);
    glorp_free(adj);
    glorp_free(edgeId);
    edges = nullptr;
    xadj = nullptr;
    adj = nullptr;
    edgeId = nullptr;
    n = 0;
    m = 0;
}

bool SimpleGraph::hasEdge(int32_t u, int32_t v) const {
    if (u < 0 || u >= n || v < 0 || v >= n || u == v) return false;
    for (int32_t e = xadj[u]; e < xadj[u + 1]; e++) {
        if (adj[e] == v) return true;
    }
    return false;
}

void PlanarEmbedding::destroy() {
    glorp_free(xadj);
    glorp_free(adj);
    xadj = nullptr;
    adj = nullptr;
    n = 0;
    m = 0;
}

void KuratowskiWitness::destroy() {
    glorp_free(edges);
    edges = nullptr;
    numEdges = 0;
    type = KuratowskiType::None;
}

void BoyerMyrvoldState::init(const SimpleGraph *graph) {
    g = graph;
    n = graph->n;
    m = graph->m;
    // By Euler's formula, any simple graph with > 3n-6 edges is non-planar;
    // capping active edges at 3n-5 preserves strict O(V) time while guaranteeing non-planarity.
    int32_t maxPlanarPlus1 = (n >= 3) ? (3 * n - 5) : m;
    usedEdges = (m > maxPlanarPlus1) ? maxPlanarPlus1 : m;

    int32_t n2 = 2 * n;
    int32_t allocN = n > 0 ? n : 1;
    int32_t allocN2 = n2 > 0 ? n2 : 1;
    int32_t maxArcs = (usedEdges > 0 ? 2 * usedEdges : 2) + 4;

    origToDfi = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    dfiToOrig = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    dfsParent = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    leastAncestor = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    lowpoint = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));

    sepHead = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    sepPrev = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    sepNext = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));

    pertHead = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    pertTail = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    pertPrev = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    pertNext = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    inPert = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(allocN), sizeof(uint8_t)));

    backHead = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    int32_t maxBack = usedEdges > 0 ? usedEdges : 1;
    backTo = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(maxBack) * sizeof(int32_t)));
    backNext = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(maxBack) * sizeof(int32_t)));
    backCount = 0;

    adjHead0 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN2) * sizeof(int32_t)));
    adjHead1 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN2) * sizeof(int32_t)));
    extLink0 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN2) * sizeof(int32_t)));
    extLink1 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN2) * sizeof(int32_t)));
    bicompFlipped = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(allocN), sizeof(uint8_t)));

    arcs = static_cast<Arc *>(glorp_malloc(static_cast<size_t>(maxArcs) * sizeof(Arc)));
    arcCount = 0;

    visited = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN2) * sizeof(int32_t)));
    backedgeFlag = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(int32_t)));
    mergeStack = static_cast<MergeEntry *>(glorp_malloc(static_cast<size_t>(allocN) * sizeof(MergeEntry)));
    mergeTop = 0;

    for (int32_t i = 0; i < n; i++) {
        origToDfi[i] = -1;
        dfiToOrig[i] = -1;
        dfsParent[i] = -1;
        leastAncestor[i] = i;
        lowpoint[i] = i;
        sepHead[i] = -1;
        sepPrev[i] = -1;
        sepNext[i] = -1;
        pertHead[i] = -1;
        pertTail[i] = -1;
        pertPrev[i] = -1;
        pertNext[i] = -1;
        backHead[i] = -1;
        backedgeFlag[i] = -1;
    }
    for (int32_t i = 0; i < n2; i++) {
        adjHead0[i] = -1;
        adjHead1[i] = -1;
        extLink0[i] = -1;
        extLink1[i] = -1;
        visited[i] = -1;
    }
    obstruction = ObstructionInfo{};
}

void BoyerMyrvoldState::destroy() {
    glorp_free(origToDfi);
    glorp_free(dfiToOrig);
    glorp_free(dfsParent);
    glorp_free(leastAncestor);
    glorp_free(lowpoint);
    glorp_free(sepHead);
    glorp_free(sepPrev);
    glorp_free(sepNext);
    glorp_free(pertHead);
    glorp_free(pertTail);
    glorp_free(pertPrev);
    glorp_free(pertNext);
    glorp_free(inPert);
    glorp_free(backHead);
    glorp_free(backTo);
    glorp_free(backNext);
    glorp_free(adjHead0);
    glorp_free(adjHead1);
    glorp_free(extLink0);
    glorp_free(extLink1);
    glorp_free(bicompFlipped);
    glorp_free(arcs);
    glorp_free(visited);
    glorp_free(backedgeFlag);
    glorp_free(mergeStack);
}

void BoyerMyrvoldState::removeSeparatedChild(int32_t p, int32_t c) {
    int32_t pr = sepPrev[c];
    int32_t nx = sepNext[c];
    if (pr != -1) sepNext[pr] = nx;
    else if (sepHead[p] == c) sepHead[p] = nx;
    if (nx != -1) sepPrev[nx] = pr;
    sepPrev[c] = -1;
    sepNext[c] = -1;
}

void BoyerMyrvoldState::pushPertinentFront(int32_t p, int32_t c) {
    if (inPert[c]) return;
    inPert[c] = 1;
    pertPrev[c] = -1;
    pertNext[c] = pertHead[p];
    if (pertHead[p] != -1) pertPrev[pertHead[p]] = c;
    else pertTail[p] = c;
    pertHead[p] = c;
}

void BoyerMyrvoldState::pushPertinentBack(int32_t p, int32_t c) {
    if (inPert[c]) return;
    inPert[c] = 1;
    pertNext[c] = -1;
    pertPrev[c] = pertTail[p];
    if (pertTail[p] != -1) pertNext[pertTail[p]] = c;
    else pertHead[p] = c;
    pertTail[p] = c;
}

void BoyerMyrvoldState::removePertinentChild(int32_t p, int32_t c) {
    if (!inPert[c]) return;
    inPert[c] = 0;
    int32_t pr = pertPrev[c];
    int32_t nx = pertNext[c];
    if (pr != -1) pertNext[pr] = nx;
    else pertHead[p] = nx;
    if (nx != -1) pertPrev[nx] = pr;
    else pertTail[p] = pr;
    pertPrev[c] = -1;
    pertNext[c] = -1;
}

void BoyerMyrvoldState::insertArcAtEnd(int32_t u, int32_t side, int32_t arc) {
    if (adjHead0[u] == -1) {
        adjHead0[u] = arc;
        adjHead1[u] = arc;
        arcs[arc].link[0] = -1;
        arcs[arc].link[1] = -1;
        return;
    }
    int32_t oldEnd = getAdjHead(u, side);
    if (arcs[oldEnd].link[0] == -1) arcs[oldEnd].link[0] = arc;
    else arcs[oldEnd].link[1] = arc;
    arcs[arc].link[0] = oldEnd;
    arcs[arc].link[1] = -1;
    setAdjHead(u, side, arc);
}

void BoyerMyrvoldState::spliceAdjacency(int32_t w, int32_t wSide, int32_t r) {
    if (adjHead0[r] == -1) return;
    if (adjHead0[w] == -1) {
        adjHead0[w] = adjHead0[r];
        adjHead1[w] = adjHead1[r];
        adjHead0[r] = -1;
        adjHead1[r] = -1;
        return;
    }
    int32_t wEnd = getAdjHead(w, wSide);
    int32_t rJoin = getAdjHead(r, 1 - wSide);
    if (arcs[wEnd].link[0] == -1) arcs[wEnd].link[0] = rJoin;
    else arcs[wEnd].link[1] = rJoin;
    if (arcs[rJoin].link[0] == -1) arcs[rJoin].link[0] = wEnd;
    else arcs[rJoin].link[1] = wEnd;

    setAdjHead(w, wSide, getAdjHead(r, wSide));
    adjHead0[r] = -1;
    adjHead1[r] = -1;
}

int32_t BoyerMyrvoldState::addEdgeArcs(int32_t u, int32_t uSide, int32_t v, int32_t vSide) {
    int32_t a0 = arcCount++;
    int32_t a1 = arcCount++;
    arcs[a0].target = v;
    arcs[a1].target = u;
    insertArcAtEnd(u, uSide, a0);
    insertArcAtEnd(v, vSide, a1);
    return a0;
}

// Iterative O(V) DFS: assigns DFIs, computes leastAncestor & lowpoint, builds
// bucket-sorted separatedDFSChildList, and creates single-edge tree bicomps.
void BoyerMyrvoldState::runDFS() {
    int32_t *stackOrig = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    int32_t *stackIter = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    int32_t dfiTimer = 0;

    for (int32_t start = 0; start < n; start++) {
        if (origToDfi[start] != -1) continue;

        int32_t sp = 0;
        origToDfi[start] = dfiTimer;
        dfiToOrig[dfiTimer] = start;
        dfsParent[dfiTimer] = -1;
        leastAncestor[dfiTimer] = dfiTimer;
        lowpoint[dfiTimer] = dfiTimer;
        dfiTimer++;

        stackOrig[sp] = start;
        stackIter[sp] = g->xadj[start];
        sp++;

        while (sp > 0) {
            int32_t uOrig = stackOrig[sp - 1];
            int32_t uDfi = origToDfi[uOrig];
            int32_t &ei = stackIter[sp - 1];

            if (ei < g->xadj[uOrig + 1]) {
                int32_t eId = g->edgeId[ei];
                int32_t vOrig = g->adj[ei];
                ei++;
                if (eId >= usedEdges) continue;

                int32_t vDfi = origToDfi[vOrig];
                if (vDfi == -1) {
                    vDfi = dfiTimer++;
                    origToDfi[vOrig] = vDfi;
                    dfiToOrig[vDfi] = vOrig;
                    dfsParent[vDfi] = uDfi;
                    leastAncestor[vDfi] = vDfi;
                    lowpoint[vDfi] = vDfi;

                    stackOrig[sp] = vOrig;
                    stackIter[sp] = g->xadj[vOrig];
                    sp++;
                } else if (vDfi < uDfi && vDfi != dfsParent[uDfi]) {
                    // Back edge from ancestor vDfi to descendant uDfi
                    if (vDfi < leastAncestor[uDfi]) {
                        leastAncestor[uDfi] = vDfi;
                    }
                    backTo[backCount] = uDfi;
                    backNext[backCount] = backHead[vDfi];
                    backHead[vDfi] = backCount++;
                }
            } else {
                sp--;
                if (leastAncestor[uDfi] < lowpoint[uDfi]) {
                    lowpoint[uDfi] = leastAncestor[uDfi];
                }
                int32_t pDfi = dfsParent[uDfi];
                if (pDfi != -1 && lowpoint[uDfi] < lowpoint[pDfi]) {
                    lowpoint[pDfi] = lowpoint[uDfi];
                }
            }
        }
    }

    glorp_free(stackIter);
    glorp_free(stackOrig);

    // O(V) bucket sort DFS children by lowpoint into separatedDFSChildList[parent]
    int32_t *bucketHead = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    int32_t *bucketNext = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    int32_t *sepTail = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) {
        bucketHead[i] = -1;
        bucketNext[i] = -1;
        sepTail[i] = -1;
    }

    for (int32_t c = 0; c < n; c++) {
        if (dfsParent[c] != -1) {
            int32_t lp = lowpoint[c];
            bucketNext[c] = bucketHead[lp];
            bucketHead[lp] = c;
        }
    }

    for (int32_t lp = 0; lp < n; lp++) {
        for (int32_t c = bucketHead[lp]; c != -1; c = bucketNext[c]) {
            int32_t p = dfsParent[c];
            sepPrev[c] = sepTail[p];
            sepNext[c] = -1;
            if (sepTail[p] != -1) sepNext[sepTail[p]] = c;
            else sepHead[p] = c;
            sepTail[p] = c;
        }
    }

    glorp_free(sepTail);
    glorp_free(bucketNext);
    glorp_free(bucketHead);

    // Create initial 1-edge bicomp {r = n+c, c} for every DFS tree edge (p, c)
    for (int32_t c = 0; c < n; c++) {
        if (dfsParent[c] != -1) {
            int32_t r = n + c;
            addEdgeArcs(r, 0, c, 0);
            extLink0[r] = c;
            extLink1[r] = c;
            extLink0[c] = r;
            extLink1[c] = r;
            bicompFlipped[c] = 0;
        }
    }
}

} // namespace bm
