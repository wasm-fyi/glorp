#include "bm_embed.hpp"

namespace bm {

namespace {

inline int32_t getEntrySide(const BoyerMyrvoldState &st, int32_t cur, int32_t prev, int32_t prevOutSide) {
    int32_t l0 = st.extLink0[cur];
    int32_t l1 = st.extLink1[cur];
    if (l0 != l1) {
        return (l0 == prev) ? 0 : 1;
    }
    // 2-vertex bicomp: both external face links point to prev.
    return 1 - prevOutSide;
}

inline void stepExternalFace(const BoyerMyrvoldState &st, int32_t &cur, int32_t &outSide) {
    int32_t prev = cur;
    int32_t prevOut = outSide;
    cur = st.getExtLink(prev, prevOut);
    int32_t inSide = getEntrySide(st, cur, prev, prevOut);
    outSide = 1 - inSide;
}

// Boyer-Myrvold Walkup: marks pertinent bicomp roots from descendant w up to ancestor v.
void walkup(BoyerMyrvoldState &st, int32_t v, int32_t w) {
    st.backedgeFlag[w] = v;

    int32_t x = w, xOut = 0;
    int32_t y = w, yOut = 1;

    while (x != v) {
        if (st.visited[x] == v || st.visited[y] == v) {
            break;
        }
        st.visited[x] = v;
        st.visited[y] = v;

        int32_t r = -1;
        if (x >= st.n) r = x;
        else if (y >= st.n) r = y;

        if (r != -1) {
            int32_t c = r - st.n;
            int32_t p = st.dfsParent[c];
            if (p != v) {
                if (st.lowpoint[c] < v) {
                    st.pushPertinentBack(p, c);
                } else {
                    st.pushPertinentFront(p, c);
                }
            }
            x = p; xOut = 0;
            y = p; yOut = 1;
        } else {
            stepExternalFace(st, x, xOut);
            stepExternalFace(st, y, yOut);
        }
    }
}

// Merges all stacked bicomps along the current Walkdown path (LIFO order).
void mergeBicomps(BoyerMyrvoldState &st) {
    while (st.mergeTop > 0) {
        MergeEntry e = st.mergeStack[--st.mergeTop];
        int32_t w = e.parentW;
        int32_t wIn = e.parentWIn;
        int32_t r = e.childR;
        int32_t rOut = e.childROut;
        int32_t c = r - st.n;

        st.removePertinentChild(w, c);
        st.removeSeparatedChild(w, c);

        // Orientation check: r's rOut side must connect to w's wIn side, and r's (1 - rOut) side
        // becomes w's new wIn side. Flip r iff rOut == wIn.
        if (rOut == wIn) {
            st.bicompFlipped[c] ^= 1;
            int32_t tmpA = st.adjHead0[r];
            st.adjHead0[r] = st.adjHead1[r];
            st.adjHead1[r] = tmpA;
            int32_t tmpE = st.extLink0[r];
            st.extLink0[r] = st.extLink1[r];
            st.extLink1[r] = tmpE;
        }

        // Splice r's adjacency list onto w's wIn side.
        st.spliceAdjacency(w, wIn, r);

        // Update external face seam between w and r's outer neighbor z = extLink[r][wIn].
        int32_t z = st.getExtLink(r, wIn);
        st.setExtLink(w, wIn, z);
        if (st.extLink0[z] == r) st.extLink0[z] = w;
        if (st.extLink1[z] == r) st.extLink1[z] = w;

        st.extLink0[r] = -1;
        st.extLink1[r] = -1;
    }
}

// Finds first active (pertinent or externally active) vertex walking from `r` along `side`.
int32_t firstActiveFromRoot(const BoyerMyrvoldState &st, int32_t r, int32_t side, int32_t v,
                            int32_t &outInSide) {
    int32_t cur = st.getExtLink(r, side);
    int32_t inSide = getEntrySide(st, cur, r, side);
    while (cur != r) {
        if (st.isPertinent(cur, v) || st.isExternallyActive(cur, v)) {
            outInSide = inSide;
            return cur;
        }
        int32_t outSide = 1 - inSide;
        int32_t next = st.getExtLink(cur, outSide);
        inSide = getEntrySide(st, next, cur, outSide);
        cur = next;
    }
    outInSide = 0;
    return r;
}

// Boyer-Myrvold Walkdown: embeds back edges from v into DFS child bicomp rooted at `root = n + c`.
// Returns true if Walkdown completed cleanly, false if an obstruction was hit inside a sub-bicomp.
bool walkdown(BoyerMyrvoldState &st, int32_t v, int32_t root) {
    st.mergeTop = 0;
    int32_t stopVert[2] = {-1, -1};

    for (int32_t rootSide = 0; rootSide < 2; rootSide++) {
        int32_t w = st.getExtLink(root, rootSide);
        int32_t wIn = getEntrySide(st, w, root, rootSide);

        while (w != root) {
            if (st.backedgeFlag[w] == v) {
                mergeBicomps(st);
                st.backedgeFlag[w] = -1;

                // Embed back edge (root, w) closing side `rootSide` of root and side `wIn` of w.
                st.addEdgeArcs(root, rootSide, w, wIn);
                st.setExtLink(root, rootSide, w);
                st.setExtLink(w, wIn, root);
            }

            if (st.pertHead[w] != -1) {
                int32_t childC = st.pertHead[w];
                int32_t childR = st.n + childC;

                int32_t in0 = 0, in1 = 0;
                int32_t a0 = firstActiveFromRoot(st, childR, 0, v, in0);
                int32_t a1 = firstActiveFromRoot(st, childR, 1, v, in1);

                int32_t chosenSide = -1;
                int32_t chosenW = -1;
                int32_t chosenIn = 0;

                if (a0 != childR && st.isInternallyActive(a0, v)) {
                    chosenSide = 0; chosenW = a0; chosenIn = in0;
                } else if (a1 != childR && st.isInternallyActive(a1, v)) {
                    chosenSide = 1; chosenW = a1; chosenIn = in1;
                } else if (a0 != childR && st.isPertinent(a0, v)) {
                    chosenSide = 0; chosenW = a0; chosenIn = in0;
                } else if (a1 != childR && st.isPertinent(a1, v)) {
                    chosenSide = 1; chosenW = a1; chosenIn = in1;
                } else {
                    // Both sides of pertinent bicomp `childR` are blocked by externally active stopping vertices!
                    st.obstruction.valid = true;
                    st.obstruction.failingV = v;
                    st.obstruction.bicompRoot = childR;
                    st.obstruction.stopX = a0;
                    st.obstruction.stopY = a1;
                    return false;
                }

                st.mergeStack[st.mergeTop++] = MergeEntry{w, wIn, childR, chosenSide};
                w = chosenW;
                wIn = chosenIn;
            } else if (!st.isExternallyActive(w, v)) {
                // Inactive vertex: advance along external face.
                int32_t wOut = 1 - wIn;
                int32_t next = st.getExtLink(w, wOut);
                wIn = getEntrySide(st, next, w, wOut);
                w = next;
            } else {
                // Externally active stopping vertex (not pertinent): stop this side of Walkdown.
                stopVert[rootSide] = w;
                break;
            }
        }
        if (st.mergeTop > 0) {
            // If we somehow stopped while descended into a pertinent bicomp, clear stack.
            st.mergeTop = 0;
        }
    }

    (void)stopVert;
    return true;
}

// Reconstructs final oriented combinatorial planar embedding in original vertex IDs.
void extractPlanarEmbedding(BoyerMyrvoldState &st, PlanarEmbedding &emb) {
    int32_t n = st.n;
    // 1. Splice any remaining unmerged virtual roots (bridges / articulation bicomps) onto their DFS parent.
    for (int32_t c = 0; c < n; c++) {
        int32_t p = st.dfsParent[c];
        if (p != -1) {
            int32_t r = n + c;
            if (st.adjHead0[r] != -1) {
                st.spliceAdjacency(p, 0, r);
            }
        }
    }

    // 2. Propagate lazy bicomp flip bits top-down along the DFS forest (DFI order 0..n-1 is topological!).
    uint8_t *totalFlip = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(n > 0 ? n : 1), sizeof(uint8_t)));
    for (int32_t u = 0; u < n; u++) {
        int32_t p = st.dfsParent[u];
        if (p != -1) {
            totalFlip[u] = totalFlip[p] ^ st.bicompFlipped[u];
        }
        if (totalFlip[u]) {
            int32_t tmp = st.adjHead0[u];
            st.adjHead0[u] = st.adjHead1[u];
            st.adjHead1[u] = tmp;
        }
    }
    glorp_free(totalFlip);

    // 3. Emit cyclic adjacency CSR indexed by original vertex IDs.
    emb.n = n;
    emb.m = st.usedEdges;
    emb.xadj = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n + 1), sizeof(int32_t)));
    emb.adj = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(emb.m > 0 ? 2 * emb.m : 1) * sizeof(int32_t)));

    // First pass: count degree per original vertex
    for (int32_t uOrig = 0; uOrig < n; uOrig++) {
        int32_t uDfi = st.origToDfi[uOrig];
        int32_t deg = 0;
        int32_t cur = st.adjHead0[uDfi];
        int32_t prev = -1;
        while (cur != -1) {
            deg++;
            int32_t next = (st.arcs[cur].link[0] == prev) ? st.arcs[cur].link[1] : st.arcs[cur].link[0];
            prev = cur;
            cur = next;
        }
        emb.xadj[uOrig + 1] = emb.xadj[uOrig] + deg;
    }

    // Second pass: write cyclic neighbor list in original vertex IDs
    for (int32_t uOrig = 0; uOrig < n; uOrig++) {
        int32_t uDfi = st.origToDfi[uOrig];
        int32_t pos = emb.xadj[uOrig];
        int32_t cur = st.adjHead0[uDfi];
        int32_t prev = -1;
        while (cur != -1) {
            int32_t nbrDfi = st.realVertex(st.arcs[cur].target);
            emb.adj[pos++] = st.dfiToOrig[nbrDfi];
            int32_t next = (st.arcs[cur].link[0] == prev) ? st.arcs[cur].link[1] : st.arcs[cur].link[0];
            prev = cur;
            cur = next;
        }
    }
}

} // namespace

bool runBoyerMyrvold(BoyerMyrvoldState &state, PlanarEmbedding *outEmbedding) {
    state.runDFS();
    int32_t n = state.n;

    // Collect DFS children per vertex in a compact list for fast iteration
    int32_t *childHead = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    int32_t *childNext = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n > 0 ? n : 1) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) {
        childHead[i] = -1;
        childNext[i] = -1;
    }
    for (int32_t c = n - 1; c >= 0; c--) {
        int32_t p = state.dfsParent[c];
        if (p != -1) {
            childNext[c] = childHead[p];
            childHead[p] = c;
        }
    }

    bool planar = true;
    for (int32_t v = n - 1; v >= 0 && planar; v--) {
        // Phase 1: Walkup for every back edge (v, w)
        for (int32_t be = state.backHead[v]; be != -1; be = state.backNext[be]) {
            walkup(state, v, state.backTo[be]);
        }

        // Phase 2: Walkdown for every DFS child c of v
        for (int32_t c = childHead[v]; c != -1; c = childNext[c]) {
            if (!walkdown(state, v, n + c)) {
                planar = false;
                break;
            }
        }

        // Phase 3: Check if any back edge (v, w) failed to embed
        if (planar) {
            for (int32_t be = state.backHead[v]; be != -1; be = state.backNext[be]) {
                int32_t w = state.backTo[be];
                if (state.backedgeFlag[w] == v) {
                    planar = false;
                    state.obstruction.valid = true;
                    state.obstruction.failingV = v;
                    state.obstruction.unembeddedW = w;
                    // Find DFS child c of v that is an ancestor of w
                    int32_t anc = w;
                    while (anc != -1 && state.dfsParent[anc] != v) {
                        anc = state.dfsParent[anc];
                    }
                    if (anc != -1) {
                        int32_t r = n + anc;
                        state.obstruction.bicompRoot = r;
                        int32_t in0 = 0, in1 = 0;
                        state.obstruction.stopX = firstActiveFromRoot(state, r, 0, v, in0);
                        state.obstruction.stopY = firstActiveFromRoot(state, r, 1, v, in1);
                    }
                    break;
                }
            }
        }
    }

    glorp_free(childNext);
    glorp_free(childHead);

    if (!planar) {
        return false;
    }

    // If original graph had > 3n-6 edges (so usedEdges < m), it is non-planar by Euler!
    if (state.usedEdges < state.m) {
        return false;
    }

    if (outEmbedding != nullptr) {
        extractPlanarEmbedding(state, *outEmbedding);
    }
    return true;
}

bool isGraphPlanar(const SimpleGraph &g) {
    if (g.n <= 4) return true;
    if (g.m > 3 * g.n - 6) return false;
    BoyerMyrvoldState st;
    st.init(&g);
    bool res = runBoyerMyrvold(st, nullptr);
    st.destroy();
    return res;
}

} // namespace bm
