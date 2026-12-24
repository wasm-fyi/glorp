int popcount32(int x) {
    int c = 0;
    for (; x != 0; ) {
        x = x & (x - 1);
        c = c + 1;
    }
    return c;
}

int regalloc_trial(int *adj, int *removed, int *stk, int *color, int n, int k, int *rng) {
    int i;
    int j;
    int step;
    int sp = 0;
    int pick;
    int deg;
    int max_deg;
    int node;
    int used;
    int mask;
    int c;
    int spills = 0;
    int hash = 610839776;

    for (i = 0; i < n; i = i + 1) {
        adj[i] = 0;
        removed[i] = 0;
        color[i] = -1;
    }
    for (i = 0; i < n; i = i + 1) {
        for (j = i + 1; j < n; j = j + 1) {
            *rng = (*rng) * 1664525 + 1013904223;
            if (((*rng) >> 28) < 4) {
                adj[i] = adj[i] | (1 << j);
                adj[j] = adj[j] | (1 << i);
            }
        }
    }

    mask = (-1);
    for (step = 0; step < n; step = step + 1) {
        pick = -1;
        for (i = 0; i < n; i = i + 1) {
            if (!removed[i]) {
                deg = popcount32(adj[i] & mask);
                if (deg < k) {
                    pick = i;
                    break;
                }
            }
        }
        if (pick < 0) {
            max_deg = -1;
            for (i = 0; i < n; i = i + 1) {
                if (!removed[i]) {
                    deg = popcount32(adj[i] & mask);
                    if (deg > max_deg) {
                        max_deg = deg;
                        pick = i;
                    }
                }
            }
        }
        removed[pick] = 1;
        mask = mask & (~(1 << pick));
        stk[sp] = pick;
        sp = sp + 1;
    }

    for (; sp > 0; ) {
        sp = sp - 1;
        node = stk[sp];
        used = 0;
        for (i = 0; i < n; i = i + 1) {
            if (((adj[node] >> i) & 1) != 0 && color[i] >= 0) {
                used = used | (1 << color[i]);
            }
        }
        c = -1;
        for (i = 0; i < k; i = i + 1) {
            if (((used >> i) & 1) == 0) {
                c = i;
                break;
            }
        }
        color[node] = c;
        if (c < 0) {
            spills = spills + 1;
        }
    }

    for (i = 0; i < n; i = i + 1) {
        hash = (hash * 31) ^ (color[i] + 17);
    }
    return hash ^ (spills * 1009);
}

extern int benchmark() {
    int *adj = (int *)1024;
    int *removed = (int *)2048;
    int *stk = (int *)3072;
    int *color = (int *)4096;
    int *rng = (int *)5120;
    int t;
    int checksum = 1369949145;

    *rng = 1985229328;
    for (t = 0; t < 8; t = t + 1) {
        checksum = (checksum * 16777619) ^ regalloc_trial(adj, removed, stk, color, 32, 6, rng);
    }
    return checksum;
}
