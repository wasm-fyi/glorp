module dsu;

import types;

@nogc nothrow:

struct DisjointSet {
@nogc nothrow:
    int[MAX_NODES] parent;
    int[MAX_NODES] rank;

    void reset(int n) {
        for (int i = 0; i < n; ++i) {
            parent[i] = i;
            rank[i] = 0;
        }
    }

    int find(int x) {
        int r = x;
        while (parent[r] != r) {
            r = parent[r];
        }
        int cur = x;
        while (cur != r) {
            int nxt = parent[cur];
            parent[cur] = r;
            cur = nxt;
        }
        return r;
    }

    // Union with explicit representative `rep` kept as root if keepRoot is true,
    // or union-by-rank otherwise.
    bool unite(int a, int b) {
        int ra = find(a);
        int rb = find(b);
        if (ra == rb) return false;
        if (rank[ra] < rank[rb]) {
            parent[ra] = rb;
        } else if (rank[ra] > rank[rb]) {
            parent[rb] = ra;
        } else {
            parent[rb] = ra;
            rank[ra] += 1;
        }
        return true;
    }

    void redirectTo(int child, int rep) {
        int rc = find(child);
        int rr = find(rep);
        if (rc != rr) {
            parent[rc] = rr;
        }
    }
}
