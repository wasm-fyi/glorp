extern int benchmark() {
    int *head = (int *)1024;
    int *to = (int *)2048;
    int *indeg = (int *)4096;
    int *q = (int *)5120;
    int *layer = (int *)6144;
    int *cost = (int *)7168;
    int *crit = (int *)8192;
    int n = 80;
    int i;
    int e = 0;

    for (i = 0; i < n; i = i + 1) {
        indeg[i] = 0;
        layer[i] = 0;
        cost[i] = 3 + ((i * 11 + 5) & 15);
        crit[i] = cost[i];
    }

    for (i = 0; i < n; i = i + 1) {
        head[i] = e;
        int k;
        for (k = 1; k <= 4; k = k + 1) {
            int v = i + k + ((i * k) & 7);
            if (v < n) {
                to[e] = v;
                e = e + 1;
                indeg[v] = indeg[v] + 1;
            }
        }
    }
    head[n] = e;

    int qh = 0;
    int qt = 0;
    for (i = 0; i < n; i = i + 1) {
        if (indeg[i] == 0) {
            q[qt] = i;
            qt = qt + 1;
        }
    }

    int visited = 0;
    int max_layer = 0;
    int max_crit = 0;
    int acc = 0;

    for (; qh < qt; ) {
        int u = q[qh];
        qh = qh + 1;
        visited = visited + 1;
        if (layer[u] > max_layer) { max_layer = layer[u]; }
        if (crit[u] > max_crit) { max_crit = crit[u]; }
        acc = (acc * 31 + u + layer[u] * 7 + crit[u]) & 2147483647;

        int ei;
        for (ei = head[u]; ei < head[u + 1]; ei = ei + 1) {
            int v = to[ei];
            if (layer[u] + 1 > layer[v]) {
                layer[v] = layer[u] + 1;
            }
            if (crit[u] + cost[v] > crit[v]) {
                crit[v] = crit[u] + cost[v];
            }
            indeg[v] = indeg[v] - 1;
            if (indeg[v] == 0) {
                q[qt] = v;
                qt = qt + 1;
            }
        }
    }

    return acc ^ (visited * 17) ^ (max_layer * 97) ^ (max_crit * 13);
}
