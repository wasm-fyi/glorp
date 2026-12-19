module taxonomy;

nothrow @nogc:

enum int MAX_NODES = 768;
enum int MAX_EULER = 2 * MAX_NODES;
enum int LOG_EULER = 11;

enum Rank : ubyte {
    Unclassified = 0,
    Root = 1,
    Superkingdom = 2,
    Phylum = 3,
    Class = 4,
    Order = 5,
    Family = 6,
    Genus = 7,
    Species = 8,
}

struct TaxonomyTree {
    int numNodes;
    int[MAX_NODES] parent;
    int[MAX_NODES] firstChild;
    int[MAX_NODES] nextSibling;
    Rank[MAX_NODES] rank;
    ushort[MAX_NODES] depth;

    // Euler tour + Sparse Table RMQ for O(1) LCA
    int eulerLen;
    ushort[MAX_EULER] eulerNode;
    ushort[MAX_EULER] eulerDepth;
    int[MAX_NODES] firstOcc;
    ushort[MAX_EULER][LOG_EULER] rmq;
    ubyte[MAX_EULER + 1] log2Tbl;

    // Leaf species range
    int numSpecies;
    int[MAX_NODES] speciesIds;
}

pragma(inline, true)
ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void addChild(TaxonomyTree* t, int parentId, int childId, Rank r) {
    t.parent[childId] = parentId;
    t.rank[childId] = r;
    t.depth[childId] = cast(ushort)(t.depth[parentId] + 1);
    t.firstChild[childId] = -1;
    t.nextSibling[childId] = t.firstChild[parentId];
    t.firstChild[parentId] = childId;
}

private void buildEulerIterative(TaxonomyTree* t) {
    // Iterative DFS for Euler tour (avoids recursion depth issues in Wasm stack)
    int[MAX_NODES] stackNode;
    int[MAX_NODES] stackNextChild;
    int sp = 0;

    t.eulerLen = 0;
    stackNode[0] = 1; // node 1 = Root (0 reserved for Unclassified)
    stackNextChild[0] = t.firstChild[1];
    t.firstOcc[1] = 0;
    t.eulerNode[t.eulerLen] = 1;
    t.eulerDepth[t.eulerLen] = t.depth[1];
    t.eulerLen++;

    while (sp >= 0) {
        int u = stackNode[sp];
        int c = stackNextChild[sp];
        if (c != -1) {
            stackNextChild[sp] = t.nextSibling[c];
            sp++;
            stackNode[sp] = c;
            stackNextChild[sp] = t.firstChild[c];
            t.firstOcc[c] = t.eulerLen;
            t.eulerNode[t.eulerLen] = cast(ushort)c;
            t.eulerDepth[t.eulerLen] = t.depth[c];
            t.eulerLen++;
        } else {
            sp--;
            if (sp >= 0) {
                int p = stackNode[sp];
                t.eulerNode[t.eulerLen] = cast(ushort)p;
                t.eulerDepth[t.eulerLen] = t.depth[p];
                t.eulerLen++;
            }
        }
    }

    t.log2Tbl[1] = 0;
    for (int i = 2; i <= t.eulerLen; i++) {
        t.log2Tbl[i] = cast(ubyte)(t.log2Tbl[i >> 1] + 1);
    }

    for (int i = 0; i < t.eulerLen; i++) {
        t.rmq[0][i] = cast(ushort)i;
    }
    for (int k = 1; k < LOG_EULER; k++) {
        int len = 1 << k;
        int half = len >> 1;
        if (len > t.eulerLen) break;
        for (int i = 0; i + len <= t.eulerLen; i++) {
            ushort l = t.rmq[k - 1][i];
            ushort r = t.rmq[k - 1][i + half];
            t.rmq[k][i] = (t.eulerDepth[l] <= t.eulerDepth[r]) ? l : r;
        }
    }
}

void buildTaxonomy(TaxonomyTree* t, ulong seed) {
    for (int i = 0; i < MAX_NODES; i++) {
        t.parent[i] = 0;
        t.firstChild[i] = -1;
        t.nextSibling[i] = -1;
        t.rank[i] = Rank.Unclassified;
        t.depth[i] = 0;
        t.firstOcc[i] = 0;
    }

    // Node 1 = Root
    t.parent[1] = 0;
    t.rank[1] = Rank.Root;
    t.depth[1] = 0;
    int nextId = 2;
    t.numSpecies = 0;

    // 3 Superkingdoms (Bacteria, Archaea, Viruses)
    int[3] sks;
    for (int s = 0; s < 3; s++) {
        int sk = nextId++;
        sks[s] = sk;
        addChild(t, 1, sk, Rank.Superkingdom);

        int nPhyla = (s == 0) ? 4 : 2;
        for (int p = 0; p < nPhyla; p++) {
            int ph = nextId++;
            addChild(t, sk, ph, Rank.Phylum);

            int nClasses = 2;
            for (int c = 0; c < nClasses; c++) {
                int cl = nextId++;
                addChild(t, ph, cl, Rank.Class);

                int nOrders = 2;
                for (int o = 0; o < nOrders; o++) {
                    int orId = nextId++;
                    addChild(t, cl, orId, Rank.Order);

                    int nFamilies = 2;
                    for (int f = 0; f < nFamilies; f++) {
                        int fm = nextId++;
                        addChild(t, orId, fm, Rank.Family);

                        int nGenera = 2;
                        for (int g = 0; g < nGenera; g++) {
                            int gn = nextId++;
                            addChild(t, fm, gn, Rank.Genus);

                            int nSp = 2 + cast(int)(splitmix64(seed) & 1UL);
                            for (int sp = 0; sp < nSp; sp++) {
                                if (nextId >= MAX_NODES) break;
                                int spId = nextId++;
                                addChild(t, gn, spId, Rank.Species);
                                t.speciesIds[t.numSpecies++] = spId;
                            }
                        }
                    }
                }
            }
        }
    }
    t.numNodes = nextId;
    buildEulerIterative(t);
}

int lca(const TaxonomyTree* t, int u, int v) {
    if (u <= 0) return v;
    if (v <= 0) return u;
    if (u == v) return u;
    int l = t.firstOcc[u];
    int r = t.firstOcc[v];
    if (l > r) {
        int tmp = l;
        l = r;
        r = tmp;
    }
    int k = t.log2Tbl[r - l + 1];
    ushort idxL = t.rmq[k][l];
    ushort idxR = t.rmq[k][r - (1 << k) + 1];
    ushort best = (t.eulerDepth[idxL] <= t.eulerDepth[idxR]) ? idxL : idxR;
    return cast(int)t.eulerNode[best];
}
