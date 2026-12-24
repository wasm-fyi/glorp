extern int benchmark() {
    int *eu = (int *)1024;
    int *ev = (int *)2048;
    int *ew = (int *)3072;
    int *dist = (int *)4096;
    int n = 48;
    int m = 192;
    int i;
    int s;
    int iter;

    for (i = 0; i < m; i = i + 1) {
        int u = (i * 7) % n;
        int v = (u + 1 + ((i * 5) % 11)) % n;
        int w = ((i * 23 + 11) % 60) - 8;
        if (v < u && w < 0) {
            w = -w + 4;
        }
        eu[i] = u;
        ev[i] = v;
        ew[i] = w;
    }

    int inf = 10000000;
    int acc = 0;
    int neg_cyc = 0;

    for (s = 0; s < 4; s = s + 1) {
        int src = s * 11;
        for (i = 0; i < n; i = i + 1) {
            dist[i] = inf;
        }
        dist[src] = 0;

        for (iter = 0; iter < n - 1; iter = iter + 1) {
            int changed = 0;
            for (i = 0; i < m; i = i + 1) {
                int u = eu[i];
                int v = ev[i];
                if (dist[u] < inf) {
                    int nd = dist[u] + ew[i];
                    if (nd < dist[v]) {
                        dist[v] = nd;
                        changed = 1;
                    }
                }
            }
            if (changed == 0) { break; }
        }

        for (i = 0; i < m; i = i + 1) {
            int u = eu[i];
            int v = ev[i];
            if (dist[u] < inf && dist[u] + ew[i] < dist[v]) {
                neg_cyc = neg_cyc + 1;
            }
        }

        for (i = 0; i < n; i = i + 1) {
            if (dist[i] < inf) {
                acc = (acc * 31 + dist[i] + 1024) & 2147483647;
            }
        }
    }

    return acc ^ (neg_cyc * 1009);
}
