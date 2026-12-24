int isqrt_s(int x) {
    if (x <= 0) return 0;
    int r = 1;
    for (; r * r < x && r < 46340; ) r = r << 1;
    for (int it = 0; it < 10; it++) {
        if (r == 0) return 1;
        int nr = (r + x / r) >> 1;
        if (nr >= r) break;
        r = nr;
    }
    return r;
}

extern int benchmark() {
    int *x = (int *)1024;
    int *y = (int *)2048;
    int *ox = (int *)3072;
    int *oy = (int *)4096;
    int n = 64;
    int rest = 128;

    for (int i = 0; i < n; i++) {
        x[i] = i * rest;
        y[i] = 0;
        ox[i] = x[i];
        oy[i] = 0;
    }

    for (int step = 0; step < 56; step++) {
        for (int i = 1; i < n - 1; i++) {
            int vx = ((x[i] - ox[i]) * 250) >> 8;
            int vy = ((y[i] - oy[i]) * 250) >> 8;
            ox[i] = x[i];
            oy[i] = y[i];
            x[i] += vx;
            y[i] += vy + 18;
        }

        for (int iter = 0; iter < 6; iter++) {
            for (int i = 0; i < n - 1; i++) {
                int dx = x[i + 1] - x[i];
                int dy = y[i + 1] - y[i];
                int d2 = dx * dx + dy * dy;
                int d = isqrt_s(d2);
                if (d < 1) d = 1;
                int diff = d - rest;
                int corr_x = (dx * diff) / (2 * d);
                int corr_y = (dy * diff) / (2 * d);
                if (i > 0) {
                    x[i] += corr_x;
                    y[i] += corr_y;
                }
                if (i + 1 < n - 1) {
                    x[i + 1] -= corr_x;
                    y[i + 1] -= corr_y;
                }
            }
            x[0] = 0; y[0] = 0;
            x[n - 1] = (n - 1) * rest; y[n - 1] = 0;
        }
    }

    int digest = 216613626;
    for (int i = 0; i < n; i++) {
        digest = (digest ^ (x[i] * 3 + y[i] * 7)) * 16777619;
    }
    return digest;
}
