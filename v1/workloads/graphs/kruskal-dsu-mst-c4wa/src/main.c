int dsu_find(int *par, int x) {
    int r = x;
    for (; par[r] != r; ) {
        r = par[r];
    }
    for (; par[x] != r; ) {
        int nxt = par[x];
        par[x] = r;
        x = nxt;
    }
    return r;
}

extern int benchmark() {
    int *eu = (int *)1024;
    int *ev = (int *)2560;
    int *ew = (int *)4096;
    int *par = (int *)6144;
    int *rnk = (int *)7168;
    int n = 64;
    int m = 256;
    int i;
    int j;

    int seed = 718293;
    for (i = 0; i < m; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int u = (seed >> 16) & 63;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int v = (seed >> 16) & 63;
        if (u == v) { v = (u + 1) & 63; }
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int w = 1 + ((seed >> 12) & 1023);
        eu[i] = u;
        ev[i] = v;
        ew[i] = w;
    }

    int gap = m >> 1;
    for (; gap > 0; ) {
        for (i = gap; i < m; i = i + 1) {
            int ku = eu[i];
            int kv = ev[i];
            int kw = ew[i];
            j = i;
            for (; j >= gap && ew[j - gap] > kw; ) {
                eu[j] = eu[j - gap];
                ev[j] = ev[j - gap];
                ew[j] = ew[j - gap];
                j = j - gap;
            }
            eu[j] = ku;
            ev[j] = kv;
            ew[j] = kw;
        }
        gap = gap >> 1;
    }

    for (i = 0; i < n; i = i + 1) {
        par[i] = i;
        rnk[i] = 0;
    }

    int mst_w = 0;
    int mst_e = 0;
    int acc = 0;
    for (i = 0; i < m; i = i + 1) {
        int ru = dsu_find(par, eu[i]);
        int rv = dsu_find(par, ev[i]);
        if (ru != rv) {
            if (rnk[ru] < rnk[rv]) {
                par[ru] = rv;
            } else if (rnk[ru] > rnk[rv]) {
                par[rv] = ru;
            } else {
                par[rv] = ru;
                rnk[ru] = rnk[ru] + 1;
            }
            mst_w = mst_w + ew[i];
            mst_e = mst_e + 1;
            acc = (acc * 31 + eu[i] + ev[i] + ew[i]) & 2147483647;
        }
    }

    return acc ^ (mst_w * 17) ^ (mst_e * 997);
}
