extern int benchmark() {
    int *head = (int *)1024;
    int *to = (int *)2048;
    int *color = (int *)5120;
    int *dist = (int *)6144;
    int *q = (int *)7168;
    int n = 64;
    int variant;
    int i;
    int acc = 0;

    for (variant = 0; variant < 2; variant = variant + 1) {
        int e = 0;
        for (i = 0; i < n; i = i + 1) {
            head[i] = e;
            int step1 = (i + 1) & 63;
            int step2 = (i + 63) & 63;
            int opp = (i + 7) & 63;
            int opp2 = (i + 57) & 63;
            to[e] = step1; e = e + 1;
            to[e] = step2; e = e + 1;
            to[e] = opp; e = e + 1;
            to[e] = opp2; e = e + 1;
            if (variant == 1 && (i & 7) == 0) {
                to[e] = (i + 2) & 63; e = e + 1;
            }
        }
        head[n] = e;

        int conflicts = 0;
        int diam = 0;
        int s;
        for (s = 0; s < 8; s = s + 1) {
            int src = s * 8;
            for (i = 0; i < n; i = i + 1) {
                color[i] = -1;
                dist[i] = -1;
            }
            int qh = 0;
            int qt = 0;
            color[src] = 0;
            dist[src] = 0;
            q[qt] = src; qt = qt + 1;

            for (; qh < qt; ) {
                int u = q[qh];
                qh = qh + 1;
                if (dist[u] > diam) { diam = dist[u]; }
                int ei;
                for (ei = head[u]; ei < head[u + 1]; ei = ei + 1) {
                    int v = to[ei];
                    if (color[v] == -1) {
                        color[v] = 1 - color[u];
                        dist[v] = dist[u] + 1;
                        q[qt] = v; qt = qt + 1;
                    } else if (color[v] == color[u]) {
                        conflicts = conflicts + 1;
                    }
                }
            }
            for (i = 0; i < n; i = i + 1) {
                acc = (acc * 31 + dist[i] + color[i] * 3) & 2147483647;
            }
        }
        acc = acc ^ (diam * 997) ^ (conflicts * 13);
    }

    return acc;
}
