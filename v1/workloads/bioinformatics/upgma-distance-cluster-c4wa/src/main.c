int upgma_trial(int *dist, int *active, int *sz, int *height, int n, int *rng) {
    int i;
    int j;
    int step;
    int best_i;
    int best_j;
    int best_d;
    int new_h;
    int sa;
    int sb;
    int d;
    int hash = 17;

    for (i = 0; i < n; i = i + 1) {
        active[i] = 1;
        sz[i] = 1;
        height[i] = 0;
        dist[i * n + i] = 0;
        for (j = i + 1; j < n; j = j + 1) {
            *rng = (*rng) * 1664525 + 1013904223;
            d = (int)(((*rng) >> 16) & 1023) + 32;
            dist[i * n + j] = d;
            dist[j * n + i] = d;
        }
    }

    for (step = 0; step < n - 1; step = step + 1) {
        best_i = -1;
        best_j = -1;
        best_d = 1000000000;
        for (i = 0; i < n; i = i + 1) {
            if (active[i]) {
                for (j = i + 1; j < n; j = j + 1) {
                    if (active[j] && dist[i * n + j] < best_d) {
                        best_d = dist[i * n + j];
                        best_i = i;
                        best_j = j;
                    }
                }
            }
        }
        new_h = best_d >> 1;
        hash = (hash * 16777619) ^ ((best_i << 16) | (best_j << 8) | (new_h & 255));
        hash = hash + (new_h - height[best_i]) + (new_h - height[best_j]);

        sa = sz[best_i];
        sb = sz[best_j];
        for (i = 0; i < n; i = i + 1) {
            if (active[i] && i != best_i && i != best_j) {
                d = (dist[best_i * n + i] * sa + dist[best_j * n + i] * sb) / (sa + sb);
                dist[best_i * n + i] = d;
                dist[i * n + best_i] = d;
            }
        }
        sz[best_i] = sa + sb;
        height[best_i] = new_h;
        active[best_j] = 0;
    }
    return hash;
}

extern int benchmark() {
    int *dist = (int *)1024;
    int *active = (int *)4096;
    int *sz = (int *)4608;
    int *height = (int *)5120;
    int *rng = (int *)5632;
    int t;
    int checksum = 271136839;

    *rng = 1367130551;
    for (t = 0; t < 6; t = t + 1) {
        checksum = (checksum * 31) ^ upgma_trial(dist, active, sz, height, 24, rng);
    }
    return checksum;
}
