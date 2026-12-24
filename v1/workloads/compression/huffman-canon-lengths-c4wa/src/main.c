int huffman_trial(int *wt, int *parent, int *used, int *blen, int *bl_cnt, int *next_code, int *code, int s, int *rng) {
    int i;
    int step;
    int nodes = s;
    int m1;
    int m2;
    int p;
    int depth;
    int c;
    int hash = 528734635;

    for (i = 0; i < s; i = i + 1) {
        *rng = (*rng) * 1664525 + 1013904223;
        wt[i] = (int)(((*rng) >> 18) & 1023) + 1;
        parent[i] = -1;
        used[i] = 0;
    }

    for (step = 0; step < s - 1; step = step + 1) {
        m1 = -1;
        m2 = -1;
        for (i = 0; i < nodes; i = i + 1) {
            if (!used[i]) {
                if (m1 < 0 || wt[i] < wt[m1]) {
                    m2 = m1;
                    m1 = i;
                } else if (m2 < 0 || wt[i] < wt[m2]) {
                    m2 = i;
                }
            }
        }
        used[m1] = 1;
        used[m2] = 1;
        parent[m1] = nodes;
        parent[m2] = nodes;
        wt[nodes] = wt[m1] + wt[m2];
        parent[nodes] = -1;
        used[nodes] = 0;
        nodes = nodes + 1;
    }

    for (i = 0; i < 32; i = i + 1) {
        bl_cnt[i] = 0;
        next_code[i] = 0;
    }

    for (i = 0; i < s; i = i + 1) {
        depth = 0;
        p = parent[i];
        for (; p >= 0; ) {
            depth = depth + 1;
            p = parent[p];
        }
        if (depth > 30) {
            depth = 30;
        }
        blen[i] = depth;
        bl_cnt[depth] = bl_cnt[depth] + 1;
    }

    c = 0;
    for (i = 1; i < 31; i = i + 1) {
        c = (c + bl_cnt[i - 1]) << 1;
        next_code[i] = c;
    }

    for (i = 0; i < s; i = i + 1) {
        depth = blen[i];
        code[i] = next_code[depth];
        next_code[depth] = next_code[depth] + 1;
        hash = (hash * 16777619) ^ ((depth << 20) | code[i]);
    }
    return hash;
}

extern int benchmark() {
    int *wt = (int *)1024;
    int *parent = (int *)2048;
    int *used = (int *)3072;
    int *blen = (int *)4096;
    int *bl_cnt = (int *)4608;
    int *next_code = (int *)4864;
    int *code = (int *)5120;
    int *rng = (int *)5632;
    int t;
    int checksum = 1359893119;

    *rng = 270544960;
    for (t = 0; t < 6; t = t + 1) {
        checksum = (checksum * 33) ^ huffman_trial(wt, parent, used, blen, bl_cnt, next_code, code, 64, rng);
    }
    return checksum;
}
