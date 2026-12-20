#ifndef BM_GRAPH_HPP
#define BM_GRAPH_HPP

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace bm {

struct Edge {
    int32_t u;
    int32_t v;
};

// Simple undirected input graph (vertices 0..n-1, deduplicated edges).
struct SimpleGraph {
    int32_t n = 0;
    int32_t m = 0;
    Edge *edges = nullptr;
    int32_t *xadj = nullptr;   // CSR offsets (length n+1)
    int32_t *adj = nullptr;    // CSR neighbor vertex IDs (length 2*m)
    int32_t *edgeId = nullptr; // CSR edge IDs (length 2*m)

    void init(int32_t numVertices, const Edge *edgeList, int32_t numEdges);
    void destroy();
    bool hasEdge(int32_t u, int32_t v) const;
};

// Combinatorial planar embedding (cyclic clockwise adjacency order per original vertex).
struct PlanarEmbedding {
    int32_t n = 0;
    int32_t m = 0;
    int32_t *xadj = nullptr; // length n+1
    int32_t *adj = nullptr;  // length 2*m (cyclic neighbor order around each original vertex)

    void destroy();
};

// Kuratowski subdivision witness (subset of original edges of G homeomorphic to K_5 or K_{3,3}).
enum class KuratowskiType : int32_t {
    None = 0,
    K5 = 5,
    K33 = 33
};

struct KuratowskiWitness {
    KuratowskiType type = KuratowskiType::None;
    int32_t numEdges = 0;
    Edge *edges = nullptr;

    void destroy();
};

// Half-edge arc inside Boyer-Myrvold bicomp adjacency lists.
struct Arc {
    int32_t target;   // DFI of target vertex (or virtual root for DFS tree edge; normalized via realVertex)
    int32_t link[2];  // Symmetric doubly-linked neighbors in owner's open adjacency list (-1 at ends)
};

struct MergeEntry {
    int32_t parentW;
    int32_t parentWIn;
    int32_t childR;
    int32_t childROut;
};

// Obstruction captured when Boyer-Myrvold Walkdown fails to embed a back edge.
struct ObstructionInfo {
    bool valid = false;
    int32_t failingV = -1;     // DFI of vertex v whose back edge could not be embedded
    int32_t bicompRoot = -1;   // Virtual root R = n + c of failing bicomp
    int32_t stopX = -1;        // Stopping vertex on side 0 of R
    int32_t stopY = -1;        // Stopping vertex on side 1 of R
    int32_t pertinentW = -1;   // Pertinent vertex strictly between stopX and stopY
    int32_t unembeddedW = -1;  // DFI of descendant whose back edge (failingV, unembeddedW) failed
};

// Full Boyer-Myrvold O(V) engine state.
struct BoyerMyrvoldState {
    const SimpleGraph *g = nullptr;
    int32_t n = 0;
    int32_t m = 0;
    int32_t usedEdges = 0; // capped at 3*n - 5 for strict O(V) time

    // DFS numbering & mappings between original vertex IDs and DFI [0..n-1]
    int32_t *origToDfi = nullptr;
    int32_t *dfiToOrig = nullptr;
    int32_t *dfsParent = nullptr;
    int32_t *leastAncestor = nullptr;
    int32_t *lowpoint = nullptr;

    // Separated DFS child doubly-linked lists (bucket-sorted by ascending lowpoint in O(V))
    int32_t *sepHead = nullptr;
    int32_t *sepPrev = nullptr;
    int32_t *sepNext = nullptr;

    // Pertinent bicomp doubly-linked lists per vertex (nodes are child DFIs c in 0..n-1; virtual root = n+c)
    int32_t *pertHead = nullptr;
    int32_t *pertTail = nullptr;
    int32_t *pertPrev = nullptr;
    int32_t *pertNext = nullptr;
    uint8_t *inPert = nullptr;

    // Back-edge adjacency list per vertex v (descendants w > v)
    int32_t *backHead = nullptr;
    int32_t *backTo = nullptr;
    int32_t *backNext = nullptr;
    int32_t backCount = 0;

    // Bicomp adjacency & external face structures (indexed by 0..2n-1: real DFIs 0..n-1, virtual roots n..2n-1)
    int32_t *adjHead0 = nullptr;
    int32_t *adjHead1 = nullptr;
    int32_t *extLink0 = nullptr;
    int32_t *extLink1 = nullptr;
    uint8_t *bicompFlipped = nullptr; // indexed by DFS child c in 0..n-1

    // Half-edge pool (2 arcs per embedded edge, max 2*(3n-5))
    Arc *arcs = nullptr;
    int32_t arcCount = 0;

    // Walkup / Walkdown per-iteration markers
    int32_t *visited = nullptr;
    int32_t *backedgeFlag = nullptr;
    MergeEntry *mergeStack = nullptr;
    int32_t mergeTop = 0;

    ObstructionInfo obstruction;

    void init(const SimpleGraph *graph);
    void destroy();
    void runDFS();

    inline int32_t realVertex(int32_t node) const {
        return (node >= n) ? dfsParent[node - n] : node;
    }

    inline int32_t getAdjHead(int32_t u, int32_t side) const {
        return side == 0 ? adjHead0[u] : adjHead1[u];
    }

    inline void setAdjHead(int32_t u, int32_t side, int32_t arc) {
        if (side == 0) adjHead0[u] = arc;
        else adjHead1[u] = arc;
    }

    inline int32_t getExtLink(int32_t u, int32_t side) const {
        return side == 0 ? extLink0[u] : extLink1[u];
    }

    inline void setExtLink(int32_t u, int32_t side, int32_t v) {
        if (side == 0) extLink0[u] = v;
        else extLink1[u] = v;
    }

    inline bool isPertinent(int32_t w, int32_t v) const {
        return backedgeFlag[w] == v || pertHead[w] != -1;
    }

    inline bool isExternallyActive(int32_t w, int32_t v) const {
        if (leastAncestor[w] < v) return true;
        int32_t sc = sepHead[w];
        return sc != -1 && lowpoint[sc] < v;
    }

    inline bool isInternallyActive(int32_t w, int32_t v) const {
        return isPertinent(w, v) && !isExternallyActive(w, v);
    }

    void removeSeparatedChild(int32_t p, int32_t c);
    void pushPertinentFront(int32_t p, int32_t c);
    void pushPertinentBack(int32_t p, int32_t c);
    void removePertinentChild(int32_t p, int32_t c);
    void insertArcAtEnd(int32_t u, int32_t side, int32_t arc);
    void spliceAdjacency(int32_t w, int32_t wSide, int32_t r);
    int32_t addEdgeArcs(int32_t u, int32_t uSide, int32_t v, int32_t vSide);
};

} // namespace bm

#endif // BM_GRAPH_HPP
