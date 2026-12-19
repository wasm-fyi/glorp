module chu_liu;

import types;
import dsu;
import skew_heap;

@nogc nothrow:

struct ChuLiuWorkspace {
@nogc nothrow:
    int n;
    int m;
    int root;
    DirEdge[MAX_E] edges;

    SkewHeapPool heap;
    DisjointSet superDsu;
    DisjointSet compDsu;

    int[MAX_NODES] inHeap;
    int[MAX_NODES] inEdge;
    int[MAX_NODES] pathStack;
    int[MAX_NODES] onPath;
    int[MAX_NODES] contractParent;
    int[MAX_NODES] chosenEdge;

    // Contraction log for exact O(E log V) arborescence edge reconstruction
    int[MAX_V * 4] cycleNodes;
    int[MAX_V * 4] cycleEdges;
    ContractStep[MAX_CYCLES] steps;
    int cycleBufLen;
    int numSteps;

    // Reconstructed parent edge per vertex (-1 for root)
    int[MAX_V] parentEdge;

    void initGraph(int numV, int rootVertex) {
        n = numV;
        m = 0;
        root = rootVertex;
    }

    void addEdge(int u, int v, long w) {
        if (m >= MAX_E || u == v || v == root) return;
        edges[m].u = u;
        edges[m].v = v;
        edges[m].w = w;
        m++;
    }
}

void solveChuLiu(ref ChuLiuWorkspace ws, out long totalWeight, out int cyclesContracted, out int heapMerges) {
    ws.heap.reset();
    ws.superDsu.reset(MAX_NODES);
    ws.compDsu.reset(MAX_NODES);
    ws.cycleBufLen = 0;
    ws.numSteps = 0;

    for (int i = 0; i < MAX_NODES; ++i) {
        ws.inHeap[i] = -1;
        ws.inEdge[i] = -1;
        ws.onPath[i] = 0;
        ws.contractParent[i] = -1;
        ws.chosenEdge[i] = -1;
    }
    for (int i = 0; i < ws.n; ++i) {
        ws.parentEdge[i] = -1;
    }

    for (int e = 0; e < ws.m; ++e) {
        int v = ws.edges[e].v;
        int node = ws.heap.allocNode(ws.edges[e].u, v, ws.edges[e].w, e);
        if (node != -1) {
            ws.inHeap[v] = ws.heap.merge(ws.inHeap[v], node);
        }
    }

    long total = 0;
    int cycles = 0;

    for (int start = 0; start < ws.n; ++start) {
        if (start == ws.root) continue;
        int cur = ws.superDsu.find(start);
        if (ws.compDsu.find(cur) == ws.compDsu.find(ws.root)) {
            continue;
        }

        int sp = 0;
        while (ws.compDsu.find(cur) != ws.compDsu.find(ws.root)) {
            ws.onPath[cur] = 1;
            ws.pathStack[sp++] = cur;

            int picked = -1;
            while (ws.inHeap[cur] != -1) {
                int cand = ws.heap.popMin(ws.inHeap[cur]);
                int uRep = ws.superDsu.find(ws.heap.nodes[cand].u);
                if (uRep != cur) {
                    picked = cand;
                    break;
                }
            }

            if (picked == -1) {
                for (int i = 0; i < sp; ++i) {
                    ws.onPath[ws.pathStack[i]] = 0;
                }
                sp = 0;
                break;
            }

            long w = ws.heap.nodes[picked].key;
            int origE = ws.heap.nodes[picked].origEdge;
            int uRep = ws.superDsu.find(ws.heap.nodes[picked].u);

            total += w;
            ws.inEdge[cur] = origE;

            if (ws.inHeap[cur] != -1) {
                ws.heap.applyDelta(ws.inHeap[cur], -w);
            }

            if (ws.onPath[uRep]) {
                cycles++;
                int newRep = ws.n + ws.numSteps;
                if (newRep >= MAX_NODES) {
                    for (int i = 0; i < sp; ++i) ws.onPath[ws.pathStack[i]] = 0;
                    sp = 0;
                    break;
                }

                int cycStart = ws.cycleBufLen;
                int cycLen = 0;
                int mergedHeap = -1;

                int k = sp - 1;
                while (k >= 0) {
                    int node = ws.pathStack[k];
                    ws.onPath[node] = 0;
                    if (ws.cycleBufLen < MAX_V * 4) {
                        ws.cycleNodes[ws.cycleBufLen] = node;
                        ws.cycleEdges[ws.cycleBufLen] = ws.inEdge[node];
                        ws.cycleBufLen++;
                        cycLen++;
                    }
                    mergedHeap = ws.heap.merge(mergedHeap, ws.inHeap[node]);
                    ws.inHeap[node] = -1;
                    ws.contractParent[node] = newRep;
                    ws.superDsu.redirectTo(node, newRep);
                    if (node == uRep) {
                        break;
                    }
                    k--;
                }

                sp = k;
                ws.inHeap[newRep] = mergedHeap;

                ws.steps[ws.numSteps].rep = newRep;
                ws.steps[ws.numSteps].chosenEdge = -1;
                ws.steps[ws.numSteps].cycleStart = cycStart;
                ws.steps[ws.numSteps].cycleLen = cycLen;
                ws.numSteps++;

                cur = newRep;
            } else {
                cur = uRep;
            }
        }

        for (int i = 0; i < sp; ++i) {
            int node = ws.pathStack[i];
            ws.onPath[node] = 0;
            ws.compDsu.unite(ws.root, node);
            ws.chosenEdge[node] = ws.inEdge[node];
        }
    }

    // Phase 2: Exact cycle expansion in reverse contraction order
    for (int s = ws.numSteps - 1; s >= 0; --s) {
        int newRep = ws.steps[s].rep;
        int startIdx = ws.steps[s].cycleStart;
        int len = ws.steps[s].cycleLen;
        int winnerEdge = ws.chosenEdge[newRep];
        int brokenMember = -1;

        if (winnerEdge >= 0) {
            int x = ws.edges[winnerEdge].v;
            while (x >= 0 && ws.contractParent[x] != newRep) {
                x = ws.contractParent[x];
            }
            brokenMember = x;
        }

        for (int j = 0; j < len; ++j) {
            int node = ws.cycleNodes[startIdx + j];
            if (node == brokenMember) {
                ws.chosenEdge[node] = winnerEdge;
            } else {
                ws.chosenEdge[node] = ws.cycleEdges[startIdx + j];
            }
        }
    }

    for (int v = 0; v < ws.n; ++v) {
        if (v != ws.root) {
            ws.parentEdge[v] = ws.chosenEdge[v];
        }
    }

    totalWeight = total;
    cyclesContracted = cycles;
    heapMerges = ws.heap.mergeOps;
}
