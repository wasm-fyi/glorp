int liveness_run(int *use_b, int *def_b, int *in_b, int *out_b, int *s0, int *s1, int n, int *rng) {
    int i;
    int iter;
    int changed;
    int new_out;
    int new_in;
    int hash = (-2128831035);

    for (i = 0; i < n; i = i + 1) {
        *rng = (*rng) * 1664525 + 1013904223;
        use_b[i] = ((*rng) >> 12) & 1048575;
        *rng = (*rng) * 1664525 + 1013904223;
        def_b[i] = ((*rng) >> 16) & 65535;
        in_b[i] = 0;
        out_b[i] = 0;
        if (i == n - 1) {
            s0[i] = -1;
            s1[i] = -1;
        } else {
            s0[i] = i + 1;
            *rng = (*rng) * 1664525 + 1013904223;
            if (((*rng) & 3) == 0) {
                s1[i] = (int)((((*rng) >> 8) & 65535) % (int)n);
            } else {
                s1[i] = -1;
            }
        }
    }

    changed = 1;
    iter = 0;
    for (; changed && iter < 64; ) {
        changed = 0;
        iter = iter + 1;
        for (i = n - 1; i >= 0; i = i - 1) {
            new_out = 0;
            if (s0[i] >= 0) {
                new_out = new_out | in_b[s0[i]];
            }
            if (s1[i] >= 0) {
                new_out = new_out | in_b[s1[i]];
            }
            new_in = use_b[i] | (new_out & (~def_b[i]));
            if (new_out != out_b[i] || new_in != in_b[i]) {
                out_b[i] = new_out;
                in_b[i] = new_in;
                changed = 1;
            }
        }
    }

    for (i = 0; i < n; i = i + 1) {
        hash = (hash ^ in_b[i]) * 16777619;
        hash = (hash ^ out_b[i]) * 16777619;
    }
    return hash ^ (int)iter;
}

extern int benchmark() {
    int *use_b = (int *)1024;
    int *def_b = (int *)2048;
    int *in_b = (int *)3072;
    int *out_b = (int *)4096;
    int *s0 = (int *)5120;
    int *s1 = (int *)6144;
    int *rng = (int *)7168;
    int t;
    int checksum = 324508639;

    *rng = 826366246;
    for (t = 0; t < 6; t = t + 1) {
        checksum = (checksum * 33) ^ liveness_run(use_b, def_b, in_b, out_b, s0, s1, 64, rng);
    }
    return (int)checksum;
}
