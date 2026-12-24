int run_rpo_trial(int *edges, int *color, int *stk_node, int *stk_idx, int *post, int *rpo, int n, int *rng) {
    int i;
    int e;
    int sp = 0;
    int pcnt = 0;
    int back_edges = 0;
    int u;
    int idx;
    int v;
    int hash = 1732584193;

    for (i = 0; i < n; i = i + 1) {
        color[i] = 0;
        rpo[i] = -1;
        for (e = 0; e < 3; e = e + 1) {
            if (e == 0 && i + 1 < n) {
                edges[i * 3 + e] = i + 1;
            } else {
                *rng = (*rng) * 1664525 + 1013904223;
                if (((*rng) & 3) < 2) {
                    edges[i * 3 + e] = (int)((((*rng) >> 8) & 65535) % (int)n);
                } else {
                    edges[i * 3 + e] = -1;
                }
            }
        }
    }

    color[0] = 1;
    stk_node[0] = 0;
    stk_idx[0] = 0;
    sp = 1;

    for (; sp > 0; ) {
        u = stk_node[sp - 1];
        idx = stk_idx[sp - 1];
        if (idx < 3) {
            stk_idx[sp - 1] = idx + 1;
            v = edges[u * 3 + idx];
            if (v >= 0) {
                if (color[v] == 0) {
                    color[v] = 1;
                    stk_node[sp] = v;
                    stk_idx[sp] = 0;
                    sp = sp + 1;
                } else if (color[v] == 1) {
                    back_edges = back_edges + 1;
                }
            }
        } else {
            color[u] = 2;
            post[pcnt] = u;
            pcnt = pcnt + 1;
            sp = sp - 1;
        }
    }

    for (i = 0; i < pcnt; i = i + 1) {
        u = post[pcnt - 1 - i];
        rpo[u] = i;
    }

    for (i = 0; i < n; i = i + 1) {
        hash = (hash * 16777619) ^ (rpo[i] + i * 7);
    }
    return hash ^ (back_edges * 257);
}

extern int benchmark() {
    int *edges = (int *)1024;
    int *color = (int *)2048;
    int *stk_node = (int *)3072;
    int *stk_idx = (int *)4096;
    int *post = (int *)5120;
    int *rpo = (int *)6144;
    int *rng = (int *)7168;
    int t;
    int checksum = 1013904242;

    *rng = (-17958194);
    for (t = 0; t < 8; t = t + 1) {
        checksum = (checksum * 31) ^ run_rpo_trial(edges, color, stk_node, stk_idx, post, rpo, 64, rng);
    }
    return checksum;
}
