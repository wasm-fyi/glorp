#include "bm_verify.hpp"

namespace bm {

bool verifyPlanarEmbedding(const SimpleGraph &g, const PlanarEmbedding &emb, int32_t &outFaces) {
    outFaces = 0;
    if (emb.n != g.n || emb.m != g.m) return false;
    int32_t n = g.n;
    int32_t m = g.m;
    if (m == 0) {
        outFaces = 1;
        return true;
    }
    if (emb.xadj[n] != 2 * m) return false;

    // 1. Verify exact edge-set bijection between G and emb (no missing/duplicate/fake edges).
    uint8_t *seenEdge = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(m), sizeof(uint8_t)));
    int32_t *dartSrc = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * m) * sizeof(int32_t)));
    int32_t *dartEdge = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * m) * sizeof(int32_t)));
    int32_t *edgeDart0 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m) * sizeof(int32_t)));
    int32_t *edgeDart1 = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(m) * sizeof(int32_t)));
    for (int32_t i = 0; i < m; i++) {
        edgeDart0[i] = -1;
        edgeDart1[i] = -1;
    }

    bool ok = true;
    for (int32_t u = 0; u < n && ok; u++) {
        int32_t degG = g.xadj[u + 1] - g.xadj[u];
        int32_t degE = emb.xadj[u + 1] - emb.xadj[u];
        if (degG != degE) {
            ok = false;
            break;
        }
        for (int32_t d = emb.xadj[u]; d < emb.xadj[u + 1]; d++) {
            int32_t v = emb.adj[d];
            dartSrc[d] = u;
            int32_t foundE = -1;
            for (int32_t ge = g.xadj[u]; ge < g.xadj[u + 1]; ge++) {
                if (g.adj[ge] == v) {
                    foundE = g.edgeId[ge];
                    break;
                }
            }
            if (foundE < 0) {
                ok = false;
                break;
            }
            dartEdge[d] = foundE;
            seenEdge[foundE]++;
            if (edgeDart0[foundE] == -1) edgeDart0[foundE] = d;
            else if (edgeDart1[foundE] == -1) edgeDart1[foundE] = d;
            else ok = false;
        }
    }
    for (int32_t i = 0; i < m && ok; i++) {
        if (seenEdge[i] != 2 || edgeDart0[i] < 0 || edgeDart1[i] < 0) ok = false;
    }
    if (!ok) {
        glorp_free(edgeDart1);
        glorp_free(edgeDart0);
        glorp_free(dartEdge);
        glorp_free(dartSrc);
        glorp_free(seenEdge);
        return false;
    }

    // 2. Count connected components with >= 1 edge.
    uint8_t *compVis = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(uint8_t)));
    int32_t *q = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    int32_t nonIsoComps = 0;
    int32_t nonIsoVerts = 0;
    for (int32_t s = 0; s < n; s++) {
        if (compVis[s] || emb.xadj[s] == emb.xadj[s + 1]) continue;
        nonIsoComps++;
        int32_t qh = 0, qt = 0;
        compVis[s] = 1;
        q[qt++] = s;
        while (qh < qt) {
            int32_t u = q[qh++];
            nonIsoVerts++;
            for (int32_t d = emb.xadj[u]; d < emb.xadj[u + 1]; d++) {
                int32_t v = emb.adj[d];
                if (!compVis[v]) {
                    compVis[v] = 1;
                    q[qt++] = v;
                }
            }
        }
    }
    glorp_free(q);
    glorp_free(compVis);

    // 3. Walk all 2*m directed darts around faces of the rotation system.
    uint8_t *dartVis = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(2 * m), sizeof(uint8_t)));
    int32_t faces = 0;
    int32_t visitedDarts = 0;

    for (int32_t startD = 0; startD < 2 * m; startD++) {
        if (dartVis[startD]) continue;
        faces++;
        int32_t cur = startD;
        while (!dartVis[cur]) {
            dartVis[cur] = 1;
            visitedDarts++;
            int32_t eid = dartEdge[cur];
            int32_t twin = (edgeDart0[eid] == cur) ? edgeDart1[eid] : edgeDart0[eid];
            int32_t v = dartSrc[twin];
            int32_t next = twin + 1;
            if (next >= emb.xadj[v + 1]) next = emb.xadj[v];
            cur = next;
        }
        if (cur != startD) {
            ok = false;
            break;
        }
    }

    glorp_free(dartVis);
    glorp_free(edgeDart1);
    glorp_free(edgeDart0);
    glorp_free(dartEdge);
    glorp_free(dartSrc);
    glorp_free(seenEdge);

    outFaces = faces;
    if (!ok || visitedDarts != 2 * m) return false;

    // 4. Exact Euler characteristic for genus-0 planar embedding: V - E + F == 2 * C.
    return (nonIsoVerts - m + faces) == (2 * nonIsoComps);
}

bool verifyKuratowskiWitness(const SimpleGraph &g, const KuratowskiWitness &w) {
    if (w.type != KuratowskiType::K5 && w.type != KuratowskiType::K33) return false;
    if (w.numEdges < 9 || w.edges == nullptr) return false;

    int32_t n = g.n;
    int32_t m = w.numEdges;

    // 1. Verify every witness edge actually exists in G and is unique.
    uint8_t *seenGEdge = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(g.m > 0 ? g.m : 1), sizeof(uint8_t)));
    int32_t *deg = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(int32_t)));
    for (int32_t i = 0; i < m; i++) {
        int32_t u = w.edges[i].u;
        int32_t v = w.edges[i].v;
        if (u < 0 || u >= n || v < 0 || v >= n || u == v) {
            glorp_free(deg);
            glorp_free(seenGEdge);
            return false;
        }
        int32_t found = -1;
        for (int32_t e = g.xadj[u]; e < g.xadj[u + 1]; e++) {
            if (g.adj[e] == v) {
                found = g.edgeId[e];
                break;
            }
        }
        if (found < 0 || seenGEdge[found]) {
            glorp_free(deg);
            glorp_free(seenGEdge);
            return false;
        }
        seenGEdge[found] = 1;
        deg[u]++;
        deg[v]++;
    }
    glorp_free(seenGEdge);

    // 2. Collect branch vertices (deg 3 for K_{3,3}, deg 4 for K_5); all other active vertices must have deg 2.
    int32_t expectedBranchCount = (w.type == KuratowskiType::K5) ? 5 : 6;
    int32_t expectedBranchDeg = (w.type == KuratowskiType::K5) ? 4 : 3;
    int32_t expectedReducedEdges = (w.type == KuratowskiType::K5) ? 10 : 9;

    int32_t branchId[6];
    int32_t branchCount = 0;
    int32_t *vToBranch = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) {
        vToBranch[i] = -1;
        if (deg[i] == 0 || deg[i] == 2) continue;
        if (deg[i] == expectedBranchDeg && branchCount < expectedBranchCount) {
            vToBranch[i] = branchCount;
            branchId[branchCount++] = i;
        } else {
            glorp_free(vToBranch);
            glorp_free(deg);
            return false;
        }
    }
    if (branchCount != expectedBranchCount) {
        glorp_free(vToBranch);
        glorp_free(deg);
        return false;
    }

    // 3. Build CSR of witness H and trace maximal degree-2 paths between branch vertices.
    int32_t *xadj = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n + 1), sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) xadj[i + 1] = xadj[i] + deg[i];
    int32_t *cur = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) cur[i] = xadj[i];
    int32_t *adjV = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * m) * sizeof(int32_t)));
    int32_t *adjE = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(2 * m) * sizeof(int32_t)));
    for (int32_t i = 0; i < m; i++) {
        int32_t u = w.edges[i].u;
        int32_t v = w.edges[i].v;
        int32_t pu = cur[u]++;
        adjV[pu] = v; adjE[pu] = i;
        int32_t pv = cur[v]++;
        adjV[pv] = u; adjE[pv] = i;
    }
    glorp_free(cur);

    uint8_t *usedEdge = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(m), sizeof(uint8_t)));
    uint8_t adjMat[6][6];
    for (int32_t i = 0; i < 6; i++)
        for (int32_t j = 0; j < 6; j++)
            adjMat[i][j] = 0;

    int32_t reducedEdges = 0;
    int32_t consumedEdges = 0;
    bool valid = true;

    for (int32_t bi = 0; bi < branchCount && valid; bi++) {
        int32_t startV = branchId[bi];
        for (int32_t ei = xadj[startV]; ei < xadj[startV + 1] && valid; ei++) {
            int32_t eid = adjE[ei];
            if (usedEdge[eid]) continue;
            usedEdge[eid] = 1;
            consumedEdges++;

            int32_t curr = adjV[ei];
            while (deg[curr] == 2) {
                int32_t nextV = -1;
                int32_t nextE = -1;
                for (int32_t k = xadj[curr]; k < xadj[curr + 1]; k++) {
                    if (!usedEdge[adjE[k]]) {
                        nextV = adjV[k];
                        nextE = adjE[k];
                        break;
                    }
                }
                if (nextE < 0) {
                    valid = false;
                    break;
                }
                usedEdge[nextE] = 1;
                consumedEdges++;
                curr = nextV;
            }
            if (!valid) break;
            int32_t bj = vToBranch[curr];
            if (bj < 0 || bj == bi || adjMat[bi][bj]) {
                valid = false;
                break;
            }
            adjMat[bi][bj] = 1;
            adjMat[bj][bi] = 1;
            reducedEdges++;
        }
    }

    glorp_free(usedEdge);
    glorp_free(adjE);
    glorp_free(adjV);
    glorp_free(xadj);
    glorp_free(vToBranch);
    glorp_free(deg);

    if (!valid || consumedEdges != m || reducedEdges != expectedReducedEdges) {
        return false;
    }

    // 4. Verify exact graph isomorphism to K_5 or K_{3,3}.
    if (w.type == KuratowskiType::K5) {
        for (int32_t i = 0; i < 5; i++) {
            for (int32_t j = 0; j < 5; j++) {
                if (i != j && !adjMat[i][j]) return false;
            }
        }
        return true;
    }

    // K_{3,3}: verify exact 2-coloring into two independent sets of size 3 with complete bipartite edges.
    int32_t color[6] = {-1, -1, -1, -1, -1, -1};
    int32_t q[6];
    int32_t qh = 0, qt = 0;
    color[0] = 0;
    q[qt++] = 0;
    while (qh < qt) {
        int32_t u = q[qh++];
        for (int32_t v = 0; v < 6; v++) {
            if (!adjMat[u][v]) continue;
            if (color[v] == -1) {
                color[v] = 1 - color[u];
                q[qt++] = v;
            } else if (color[v] == color[u]) {
                return false;
            }
        }
    }
    int32_t c0 = 0, c1 = 0;
    for (int32_t i = 0; i < 6; i++) {
        if (color[i] == 0) c0++;
        else if (color[i] == 1) c1++;
        else return false;
    }
    if (c0 != 3 || c1 != 3) return false;
    for (int32_t i = 0; i < 6; i++) {
        for (int32_t j = 0; j < 6; j++) {
            if (color[i] != color[j] && !adjMat[i][j]) return false;
        }
    }
    return true;
}

} // namespace bm
