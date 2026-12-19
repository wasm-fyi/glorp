module graphcut;

import types;

nothrow @nogc:

// Boykov-Kolmogorov (2004) augmenting-path max-flow / min-cut solver
// specialized for 8-connected 64x64 image graphs (4096 nodes, <= 32768 directed edges).

enum int MAX_EDGES = N_PIX * 8; // 4 undirected neighbor pairs per pixel -> 8 directed half-edges

enum ubyte TREE_FREE = 0;
enum ubyte TREE_S = 1;
enum ubyte TREE_T = 2;

enum int PARENT_NONE = -1;
enum int PARENT_TERMINAL = -2;
enum int PARENT_ORPHAN = -3;

struct Edge {
    int to = 0;
    int rev = 0;
    int next = 0;
    float cap = 0.0f;
}

struct BKGraph {
nothrow @nogc:
    Edge[MAX_EDGES] edges;
    int edgeCount;

    int[N_PIX] head;
    float[N_PIX] tCap = 0.0f;       // > 0: residual S->v capacity; < 0: residual v->T capacity
    ubyte[N_PIX] tree;       // TREE_FREE / TREE_S / TREE_T
    int[N_PIX] parentEdge;   // edge index pointing FROM node TO parent (for S: rev edge goes parent->node; for T: edge goes node->parent)
    int[N_PIX] timestamp;
    int[N_PIX] dist;

    // Active FIFO ring buffer
    int[N_PIX * 2] activeQ;
    ubyte[N_PIX] inActive;
    int qHead;
    int qTail;

    // Orphan stack
    int[N_PIX] orphans;
    int orphanTop;

    double flow = 0.0;
    int curTime;

    void reset() {
        edgeCount = 0;
        qHead = 0;
        qTail = 0;
        orphanTop = 0;
        flow = 0.0;
        curTime = 0;
        for (int i = 0; i < N_PIX; ++i) {
            head[i] = -1;
            tCap[i] = 0.0f;
            tree[i] = TREE_FREE;
            parentEdge[i] = PARENT_NONE;
            timestamp[i] = 0;
            dist[i] = 0;
            inActive[i] = 0;
        }
    }

    // Add terminal edge capacities: S -> v (capS) and v -> T (capT)
    pragma(inline, true)
    void addTermWeights(int v, float capS, float capT) {
        float c = tCap[v];
        if (c > 0.0f) capS += c;
        else capT -= c;

        if (capS < capT) {
            flow += cast(double)capS;
            tCap[v] = capS - capT; // <= 0
        } else {
            flow += cast(double)capT;
            tCap[v] = capS - capT; // >= 0
        }
    }

    // Add undirected N-link edge (u <-> v) with symmetric capacity w
    pragma(inline, true)
    void addEdge(int u, int v, float w) {
        int e1 = edgeCount;
        int e2 = edgeCount + 1;
        edgeCount += 2;

        edges[e1].to = v;
        edges[e1].rev = e2;
        edges[e1].cap = w;
        edges[e1].next = head[u];
        head[u] = e1;

        edges[e2].to = u;
        edges[e2].rev = e1;
        edges[e2].cap = w;
        edges[e2].next = head[v];
        head[v] = e2;
    }

    pragma(inline, true)
    void setActive(int v) {
        if (!inActive[v]) {
            inActive[v] = 1;
            activeQ[qTail] = v;
            qTail = (qTail + 1) & ((N_PIX * 2) - 1);
        }
    }

    pragma(inline, true)
    int popActive() {
        while (qHead != qTail) {
            int v = activeQ[qHead];
            qHead = (qHead + 1) & ((N_PIX * 2) - 1);
            inActive[v] = 0;
            if (parentEdge[v] != PARENT_NONE && tree[v] != TREE_FREE) {
                return v;
            }
        }
        return -1;
    }

    pragma(inline, true)
    void pushOrphan(int v) {
        parentEdge[v] = PARENT_ORPHAN;
        orphans[orphanTop++] = v;
    }

    // Residual capacity along tree direction from parent->child (for S) or child->parent (for T)
    pragma(inline, true)
    float treeEdgeCap(ubyte side, int eFromNodeToOther) const {
        if (side == TREE_S) {
            // In S-tree, flow goes from parent -> child; eFromNodeToOther is node->other
            return edges[eFromNodeToOther].cap;
        } else {
            // In T-tree, flow goes from other -> node; reverse edge is other->node
            return edges[edges[eFromNodeToOther].rev].cap;
        }
    }

    // Augment along path passing through middle edge `midEdge` (u -> v, where u in S-tree, v in T-tree)
    void augment(int u, int v, int midEdge) {
        enum float EPS = 1.0e-6f;
        float bottleneck = edges[midEdge].cap;

        // 1a. Trace u up to Source terminal
        int cur = u;
        while (true) {
            int pe = parentEdge[cur];
            if (pe == PARENT_TERMINAL) break;
            // pe is edge (cur -> parent); flow goes (parent -> cur) which is edges[pe].rev
            float c = edges[edges[pe].rev].cap;
            if (c < bottleneck) bottleneck = c;
            cur = edges[pe].to;
        }
        if (tCap[cur] < bottleneck) bottleneck = tCap[cur];

        // 1b. Trace v up to Sink terminal
        cur = v;
        while (true) {
            int pe = parentEdge[cur];
            if (pe == PARENT_TERMINAL) break;
            // pe is edge (cur -> parent); flow goes (cur -> parent) which is edges[pe]
            float c = edges[pe].cap;
            if (c < bottleneck) bottleneck = c;
            cur = edges[pe].to;
        }
        if (-tCap[cur] < bottleneck) bottleneck = -tCap[cur];

        if (bottleneck <= EPS) return;

        // 2. Push `bottleneck` flow through middle edge
        edges[midEdge].cap -= bottleneck;
        edges[edges[midEdge].rev].cap += bottleneck;

        // 2a. Update S-tree path u -> S
        cur = u;
        while (true) {
            int pe = parentEdge[cur];
            if (pe == PARENT_TERMINAL) break;
            int rev = edges[pe].rev;
            edges[rev].cap -= bottleneck;
            edges[pe].cap += bottleneck;
            if (edges[rev].cap <= EPS) {
                edges[rev].cap = 0.0f;
                pushOrphan(cur);
            }
            cur = edges[pe].to;
        }
        tCap[cur] -= bottleneck;
        if (tCap[cur] <= EPS) {
            tCap[cur] = 0.0f;
            pushOrphan(cur);
        }

        // 2b. Update T-tree path v -> T
        cur = v;
        while (true) {
            int pe = parentEdge[cur];
            if (pe == PARENT_TERMINAL) break;
            int rev = edges[pe].rev;
            edges[pe].cap -= bottleneck;
            edges[rev].cap += bottleneck;
            if (edges[pe].cap <= EPS) {
                edges[pe].cap = 0.0f;
                pushOrphan(cur);
            }
            cur = edges[pe].to;
        }
        tCap[cur] += bottleneck;
        if (tCap[cur] >= -EPS) {
            tCap[cur] = 0.0f;
            pushOrphan(cur);
        }

        flow += cast(double)bottleneck;
    }

    // Check if candidate parent `q` has a valid path to its tree's terminal; returns distance or -1
    int validParentDist(int q) {
        int d = 0;
        int cur = q;
        while (true) {
            if (timestamp[cur] == curTime) {
                d += dist[cur];
                return d;
            }
            int pe = parentEdge[cur];
            if (pe == PARENT_TERMINAL) {
                timestamp[cur] = curTime;
                dist[cur] = 1;
                return d + 1;
            }
            if (pe == PARENT_ORPHAN || pe == PARENT_NONE) {
                return -1;
            }
            cur = edges[pe].to;
            ++d;
            if (d > N_PIX) return -1; // safety guard
        }
    }

    // Boykov-Kolmogorov adoption phase: re-attach orphans or free them and re-activate neighbors
    void adoptOrphans() {
        enum float EPS = 1.0e-6f;
        while (orphanTop > 0) {
            int p = orphans[--orphanTop];
            ubyte side = tree[p];

            int bestEdge = PARENT_NONE;
            int bestDist = N_PIX + 10;

            for (int e = head[p]; e != -1; e = edges[e].next) {
                int q = edges[e].to;
                if (tree[q] != side) continue;
                // Check capacity in tree direction:
                //   For S-tree: q -> p must have cap > 0 (that's edges[e].rev)
                //   For T-tree: p -> q must have cap > 0 (that's edges[e])
                float cap = (side == TREE_S) ? edges[edges[e].rev].cap : edges[e].cap;
                if (cap <= EPS) continue;

                int d = validParentDist(q);
                if (d >= 0 && d < bestDist) {
                    bestDist = d;
                    bestEdge = e;
                }
            }

            if (bestEdge != PARENT_NONE) {
                parentEdge[p] = bestEdge;
                timestamp[p] = curTime;
                dist[p] = bestDist + 1;
                continue;
            }

            // No valid parent found -> scan neighbors: reactivate valid ones, orphan children of p
            for (int e = head[p]; e != -1; e = edges[e].next) {
                int q = edges[e].to;
                if (tree[q] != side) continue;
                float cap = (side == TREE_S) ? edges[edges[e].rev].cap : edges[e].cap;
                if (cap > EPS) {
                    setActive(q);
                }
                int qpe = parentEdge[q];
                if (qpe >= 0 && edges[qpe].to == p) {
                    pushOrphan(q);
                }
            }

            tree[p] = TREE_FREE;
            parentEdge[p] = PARENT_NONE;
            timestamp[p] = 0;
            dist[p] = 0;
        }
    }

    // Execute full Boykov-Kolmogorov max-flow to convergence
    double maxFlow() {
        enum float EPS = 1.0e-6f;

        // Initialize S and T search trees from non-zero terminal capacities
        for (int i = 0; i < N_PIX; ++i) {
            if (tCap[i] > EPS) {
                tree[i] = TREE_S;
                parentEdge[i] = PARENT_TERMINAL;
                timestamp[i] = 0;
                dist[i] = 1;
                setActive(i);
            } else if (tCap[i] < -EPS) {
                tree[i] = TREE_T;
                parentEdge[i] = PARENT_TERMINAL;
                timestamp[i] = 0;
                dist[i] = 1;
                setActive(i);
            }
        }

        while (true) {
            int u = -1;
            int v = -1;
            int midEdge = -1;

            // Phase 1: Growth
            while (true) {
                int p = popActive();
                if (p < 0) break;

                ubyte side = tree[p];
                bool foundPath = false;

                for (int e = head[p]; e != -1; e = edges[e].next) {
                    float cap = treeEdgeCap(side, e);
                    if (cap <= EPS) continue;

                    int q = edges[e].to;
                    ubyte qSide = tree[q];
                    if (qSide == TREE_FREE) {
                        tree[q] = side;
                        parentEdge[q] = edges[e].rev;
                        timestamp[q] = timestamp[p];
                        dist[q] = dist[p] + 1;
                        setActive(q);
                    } else if (qSide != side) {
                        // Found augmenting path between S-tree and T-tree!
                        if (side == TREE_S) {
                            u = p;
                            v = q;
                            midEdge = e;
                        } else {
                            u = q;
                            v = p;
                            midEdge = edges[e].rev;
                        }
                        // Keep p active since it may still have unscanned edges
                        setActive(p);
                        foundPath = true;
                        break;
                    }
                }
                if (foundPath) break;
            }

            if (midEdge < 0) break; // No more augmenting paths -> optimal min-cut reached!

            // Phase 2: Augmentation
            ++curTime;
            augment(u, v, midEdge);

            // Phase 3: Adoption
            adoptOrphans();
        }

        return flow;
    }

    pragma(inline, true)
    bool inSourceSet(int v) const {
        return tree[v] == TREE_S;
    }
}
