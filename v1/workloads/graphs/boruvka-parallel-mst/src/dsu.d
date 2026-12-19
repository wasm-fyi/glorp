module dsu;

@nogc nothrow:

enum uint MAX_V = 1024;

struct DSU {
@nogc nothrow:
    uint[MAX_V] parent;
    ubyte[MAX_V] rank;

    void init(uint n) {
        for (uint i = 0; i < n; i++) {
            parent[i] = i;
            rank[i] = 0;
        }
    }

    uint find(uint x) {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    }

    bool unite(uint a, uint b) {
        uint ra = find(a);
        uint rb = find(b);
        if (ra == rb) return false;
        if (rank[ra] < rank[rb]) {
            parent[ra] = rb;
        } else if (rank[ra] > rank[rb]) {
            parent[rb] = ra;
        } else {
            parent[rb] = ra;
            rank[ra]++;
        }
        return true;
    }
}
