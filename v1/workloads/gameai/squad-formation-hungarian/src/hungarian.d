module hungarian;

extern(C) @nogc nothrow:

enum MAX_SQUAD = 32;
immutable long INF_COST = 0x3FFFFFFFFFFFFFFFL;

struct HungarianResult {
    int[MAX_SQUAD] assignSlot; // unit i -> slot assignSlot[i]
    long totalCost = 0;
    bool dualOptimal = false;
}

/// Exact O(N^3) Kuhn-Munkres (Hungarian) minimum-weight bipartite matching.
/// cost[i][j] for 0 <= i, j < n.
HungarianResult solveHungarian(ref const long[MAX_SQUAD][MAX_SQUAD] cost, int n) {
    HungarianResult res;
    if (n <= 0 || n > MAX_SQUAD) return res;

    // 1-indexed potentials and matching arrays
    long[MAX_SQUAD + 1] u = 0;
    long[MAX_SQUAD + 1] v = 0;
    int[MAX_SQUAD + 1] p = 0;
    int[MAX_SQUAD + 1] way = 0;

    for (int i = 1; i <= n; i++) {
        p[0] = i;
        int j0 = 0;
        long[MAX_SQUAD + 1] minv;
        bool[MAX_SQUAD + 1] used = false;
        for (int k = 0; k <= n; k++) {
            minv[k] = INF_COST;
        }

        do {
            used[j0] = true;
            int i0 = p[j0];
            long delta = INF_COST;
            int j1 = 0;
            for (int j = 1; j <= n; j++) {
                if (!used[j]) {
                    long cur = cost[i0 - 1][j - 1] - u[i0] - v[j];
                    if (cur < minv[j]) {
                        minv[j] = cur;
                        way[j] = j0;
                    }
                    if (minv[j] < delta) {
                        delta = minv[j];
                        j1 = j;
                    }
                }
            }
            for (int j = 0; j <= n; j++) {
                if (used[j]) {
                    u[p[j]] += delta;
                    v[j] -= delta;
                } else {
                    minv[j] -= delta;
                }
            }
            j0 = j1;
        } while (p[j0] != 0);

        do {
            int j1 = way[j0];
            p[j0] = p[j1];
            j0 = j1;
        } while (j0 != 0);
    }

    for (int j = 1; j <= n; j++) {
        int i = p[j];
        if (i >= 1 && i <= n) {
            res.assignSlot[i - 1] = j - 1;
        }
    }

    long total = 0;
    for (int i = 0; i < n; i++) {
        total += cost[i][res.assignSlot[i]];
    }
    res.totalCost = total;

    // Verify LP dual feasibility and complementary slackness
    bool ok = true;
    long dualSum = 0;
    for (int i = 1; i <= n; i++) dualSum += u[i];
    for (int j = 1; j <= n; j++) dualSum += v[j];
    if (dualSum != total) ok = false;

    for (int i = 1; i <= n && ok; i++) {
        for (int j = 1; j <= n; j++) {
            if (u[i] + v[j] > cost[i - 1][j - 1]) {
                ok = false;
                break;
            }
        }
    }
    res.dualOptimal = ok;
    return res;
}
