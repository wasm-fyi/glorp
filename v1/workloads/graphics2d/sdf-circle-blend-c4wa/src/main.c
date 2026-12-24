int sdf_sqrt(int v) {
    if (v <= 0) { return 0; }
    int x = v;
    int y = (x + 1) >> 1;
    for (; y < x; ) {
        x = y;
        y = (x + v / x) >> 1;
    }
    return x;
}

int smin(int a, int b, int k) {
    int d = a - b;
    if (d < 0) { d = -d; }
    int h = k - d;
    if (h < 0) { h = 0; }
    int m = a;
    if (b < m) { m = b; }
    return m - (h * h) / (4 * k);
}

extern int benchmark() {
    int *cx = (int *)1024;
    int *cy = (int *)1280;
    int *cr = (int *)1536;
    int nc = 8;
    int i;
    int x;
    int y;

    for (i = 0; i < nc; i = i + 1) {
        cx[i] = 64 + ((i * 53 + 17) & 127);
        cy[i] = 64 + ((i * 71 + 31) & 127);
        cr[i] = 28 + (i & 3) * 12;
    }

    int inside = 0;
    int band = 0;
    int acc = 0;

    for (y = 0; y < 32; y = y + 1) {
        int py = y * 8 + 4;
        for (x = 0; x < 32; x = x + 1) {
            int px = x * 8 + 4;
            int d = 999999;
            for (i = 0; i < nc; i = i + 1) {
                int dx = px - cx[i];
                int dy = py - cy[i];
                int cd = sdf_sqrt(dx * dx + dy * dy) - cr[i];
                if (i == 0) {
                    d = cd;
                } else {
                    d = smin(d, cd, 24);
                }
            }
            if (d <= 0) {
                inside = inside + 1;
            } else if (d <= 12) {
                band = band + 1;
            }
            acc = (acc * 31 + d + 512) & 2147483647;
        }
    }

    return acc ^ (inside * 997) ^ (band * 37);
}
