int is_left(int x0, int y0, int x1, int y1, int px, int py) {
    return (x1 - x0) * (py - y0) - (px - x0) * (y1 - y0);
}

extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int n = 24;
    int i;
    int q;

    for (i = 0; i < n; i = i + 1) {
        int rad = 180;
        if ((i & 1) != 0) {
            rad = 90 + ((i * 19) & 63);
        }
        int seg = i / 6;
        int t = (i % 6) * 20;
        int dx = 0;
        int dy = 0;
        if (seg == 0) { dx = 120 - t; dy = t; }
        else if (seg == 1) { dx = -t; dy = 120 - t; }
        else if (seg == 2) { dx = t - 120; dy = -t; }
        else { dx = t; dy = t - 120; }
        px[i] = 256 + ((rad * dx) >> 7);
        py[i] = 256 + ((rad * dy) >> 7);
    }

    int seed = 881122;
    int inside = 0;
    int acc = 0;

    for (q = 0; q < 512; q = q + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int qx = 64 + ((seed >> 16) & 383);
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int qy = 64 + ((seed >> 16) & 383);

        int wn = 0;
        for (i = 0; i < n; i = i + 1) {
            int j = i + 1;
            if (j == n) { j = 0; }
            if (py[i] <= qy) {
                if (py[j] > qy) {
                    if (is_left(px[i], py[i], px[j], py[j], qx, qy) > 0) {
                        wn = wn + 1;
                    }
                }
            } else {
                if (py[j] <= qy) {
                    if (is_left(px[i], py[i], px[j], py[j], qx, qy) < 0) {
                        wn = wn - 1;
                    }
                }
            }
        }

        if (wn != 0) {
            inside = inside + 1;
            acc = (acc * 31 + qx + qy + wn) & 2147483647;
        } else {
            acc = acc ^ (qx * 3 + qy);
        }
    }

    return acc ^ (inside * 1009);
}
