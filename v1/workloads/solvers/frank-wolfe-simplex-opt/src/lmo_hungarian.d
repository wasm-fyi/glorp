module lmo_hungarian;

extern(C) @nogc nothrow:

enum uint MAX_BN = 24;
enum double H_INF = 1e30;

struct HungarianScratch {
    double[MAX_BN + 1] u;
    double[MAX_BN + 1] v;
    double[MAX_BN + 1] minv;
    int[MAX_BN + 1] p;
    int[MAX_BN + 1] way;
    bool[MAX_BN + 1] used;
}

// Exact O(n^3) Hungarian algorithm solving min_{perm} sum_i cost[i * n + perm[i]].
// 1-indexed internally (standard Jonker-Volgenant / e-maxx shortest augmenting path).
void hungarian_min_assignment(
    const double* cost,
    uint n,
    ubyte* outPerm,
    HungarianScratch* sc
) {
    for (uint i = 0; i <= n; i++) {
        sc.u[i] = 0.0;
        sc.v[i] = 0.0;
        sc.p[i] = 0;
        sc.way[i] = 0;
    }

    for (uint i = 1; i <= n; i++) {
        sc.p[0] = cast(int)i;
        int j0 = 0;
        for (uint j = 0; j <= n; j++) {
            sc.minv[j] = H_INF;
            sc.used[j] = false;
        }
        do {
            sc.used[j0] = true;
            int i0 = sc.p[j0];
            double delta = H_INF;
            int j1 = 0;
            const double* row = cost + (cast(uint)(i0 - 1)) * n;
            for (uint j = 1; j <= n; j++) {
                if (!sc.used[j]) {
                    double cur = row[j - 1] - sc.u[i0] - sc.v[j];
                    if (cur < sc.minv[j]) {
                        sc.minv[j] = cur;
                        sc.way[j] = j0;
                    }
                    if (sc.minv[j] < delta) {
                        delta = sc.minv[j];
                        j1 = cast(int)j;
                    }
                }
            }
            for (uint j = 0; j <= n; j++) {
                if (sc.used[j]) {
                    sc.u[sc.p[j]] += delta;
                    sc.v[j] -= delta;
                } else {
                    sc.minv[j] -= delta;
                }
            }
            j0 = j1;
        } while (sc.p[j0] != 0);

        do {
            int j1 = sc.way[j0];
            sc.p[j0] = sc.p[j1];
            j0 = j1;
        } while (j0 != 0);
    }

    for (uint j = 1; j <= n; j++) {
        int r = sc.p[j] - 1;
        if (r >= 0 && r < cast(int)n) {
            outPerm[r] = cast(ubyte)(j - 1);
        }
    }
}
