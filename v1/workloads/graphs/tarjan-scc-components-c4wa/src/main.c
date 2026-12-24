extern int benchmark() {
    int *head = (int *)1024;
    int *to = (int *)2048;
    int *disc = (int *)4096;
    int *low = (int *)4608;
    int *on_stk = (int *)5120;
    int *scc = (int *)5632;
    int *tstk = (int *)6144;
    int *dfs_u = (int *)6656;
    int *dfs_e = (int *)7168;
    int n = 64;
    int i;
    int e = 0;

    for (i = 0; i < n; i = i + 1) {
        head[i] = e;
        to[e] = (i + 1) & 63; e = e + 1;
        to[e] = (i * 5 + 3) & 63; e = e + 1;
        if ((i & 3) == 0) {
            to[e] = (i + 57) & 63; e = e + 1;
        }
        disc[i] = -1;
        low[i] = 0;
        on_stk[i] = 0;
        scc[i] = -1;
    }
    head[n] = e;

    int timer = 0;
    int scc_cnt = 0;
    int max_scc = 0;
    int ttop = 0;

    for (i = 0; i < n; i = i + 1) {
        if (disc[i] != -1) { continue; }
        int dtop = 0;
        disc[i] = timer;
        low[i] = timer;
        timer = timer + 1;
        tstk[ttop] = i; ttop = ttop + 1;
        on_stk[i] = 1;
        dfs_u[dtop] = i;
        dfs_e[dtop] = head[i];
        dtop = dtop + 1;

        for (; dtop > 0; ) {
            int u = dfs_u[dtop - 1];
            int ei = dfs_e[dtop - 1];
            if (ei < head[u + 1]) {
                dfs_e[dtop - 1] = ei + 1;
                int v = to[ei];
                if (disc[v] == -1) {
                    disc[v] = timer;
                    low[v] = timer;
                    timer = timer + 1;
                    tstk[ttop] = v; ttop = ttop + 1;
                    on_stk[v] = 1;
                    dfs_u[dtop] = v;
                    dfs_e[dtop] = head[v];
                    dtop = dtop + 1;
                } else if (on_stk[v] != 0) {
                    if (disc[v] < low[u]) { low[u] = disc[v]; }
                }
            } else {
                dtop = dtop - 1;
                if (dtop > 0) {
                    int p = dfs_u[dtop - 1];
                    if (low[u] < low[p]) { low[p] = low[u]; }
                }
                if (low[u] == disc[u]) {
                    int sz = 0;
                    for (; 1; ) {
                        ttop = ttop - 1;
                        int w = tstk[ttop];
                        on_stk[w] = 0;
                        scc[w] = scc_cnt;
                        sz = sz + 1;
                        if (w == u) { break; }
                    }
                    if (sz > max_scc) { max_scc = sz; }
                    scc_cnt = scc_cnt + 1;
                }
            }
        }
    }

    int cond_edges = 0;
    int acc = scc_cnt * 1009 + max_scc * 37;
    for (i = 0; i < n; i = i + 1) {
        int ei;
        for (ei = head[i]; ei < head[i + 1]; ei = ei + 1) {
            if (scc[i] != scc[to[ei]]) {
                cond_edges = cond_edges + 1;
            }
        }
        acc = (acc * 31 + scc[i] + low[i]) & 2147483647;
    }

    return acc ^ (cond_edges * 13);
}
