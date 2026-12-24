int isqrt(int v) {
    if (v <= 0) { return 0; }
    int x = v;
    int y = (x + 1) >> 1;
    for (; y < x; ) {
        x = y;
        y = (x + v / x) >> 1;
    }
    return x;
}

extern int benchmark() {
    int *parent = (int *)1024;
    int *fchild = (int *)2048;
    int *visits = (int *)3072;
    int *wins = (int *)4096;
    int *node_r = (int *)5120;
    int nodes = 1;
    int max_nodes = 200;
    int i;

    for (i = 0; i < max_nodes; i = i + 1) {
        parent[i] = -1;
        fchild[i] = -1;
        visits[i] = 0;
        wins[i] = 0;
        node_r[i] = 0;
    }

    int seed = 314159;
    int iter;
    for (iter = 0; iter < 320; iter = iter + 1) {
        int cur = 0;
        for (; fchild[cur] >= 0; ) {
            int fc = fchild[cur];
            int best_c = fc;
            int best_ucb = -1;
            int p_vis = visits[cur];
            int c;
            for (c = 0; c < 4; c = c + 1) {
                int ch = fc + c;
                int ucb = 999999;
                if (visits[ch] > 0) {
                    int mean = (wins[ch] * 256) / visits[ch];
                    int expl = (180 * isqrt(p_vis * 16)) / isqrt(visits[ch] * 16);
                    ucb = mean + expl;
                }
                if (ucb > best_ucb) {
                    best_ucb = ucb;
                    best_c = ch;
                }
            }
            cur = best_c;
        }

        if (visits[cur] > 0 && nodes + 4 <= max_nodes) {
            fchild[cur] = nodes;
            int c;
            for (c = 0; c < 4; c = c + 1) {
                int ch = nodes + c;
                parent[ch] = cur;
                node_r[ch] = ((cur * 29 + c * 47 + 13) & 63);
            }
            cur = nodes;
            nodes = nodes + 4;
        }

        seed = (seed * 1103515245 + 12345) & 2147483647;
        int rollout_val = (node_r[cur] + ((seed >> 16) & 63)) & 127;
        int win = 0;
        if (rollout_val > 58) {
            win = 1;
        }

        for (; cur >= 0; ) {
            visits[cur] = visits[cur] + 1;
            wins[cur] = wins[cur] + win;
            cur = parent[cur];
        }
    }

    int best_act = 0;
    int best_v = -1;
    int fc0 = fchild[0];
    for (i = 0; i < 4; i = i + 1) {
        if (visits[fc0 + i] > best_v) {
            best_v = visits[fc0 + i];
            best_act = i;
        }
    }

    int acc = best_act * 1009 + nodes;
    for (i = 0; i < nodes; i = i + 1) {
        acc = (acc * 31 + visits[i] + wins[i] * 3) & 2147483647;
    }
    return acc;
}
