int oct_dist(int dx, int dy) {
    if (dx < 0) { dx = -dx; }
    if (dy < 0) { dy = -dy; }
    if (dx > dy) {
        return dx + (dy >> 1);
    }
    return dy + (dx >> 1);
}

extern int benchmark() {
    int *vx = (int *)1024;
    int *vy = (int *)2048;
    int p;
    int i;
    int acc = 0;

    for (p = 0; p < 32; p = p + 1) {
        int n = 16 + (p & 15);
        for (i = 0; i < n; i = i + 1) {
            int r = 64 + ((p * 17 + i * 29) & 63);
            int q = (i * 4) / n;
            int t = ((i * 4) % n) * 128 / n;
            int dx = 0;
            int dy = 0;
            if (q == 0) { dx = 128 - t; dy = t; }
            else if (q == 1) { dx = -t; dy = 128 - t; }
            else if (q == 2) { dx = t - 128; dy = -t; }
            else { dx = t; dy = t - 128; }
            vx[i] = 256 + ((r * dx) >> 7);
            vy[i] = 256 + ((r * dy) >> 7);
        }

        int area2 = 0;
        int perim = 0;
        int minx = vx[0];
        int maxx = vx[0];
        int miny = vy[0];
        int maxy = vy[0];
        int cx = 0;
        int cy = 0;

        for (i = 0; i < n; i = i + 1) {
            int j = i + 1;
            if (j == n) { j = 0; }
            int cross = vx[i] * vy[j] - vx[j] * vy[i];
            area2 = area2 + cross;
            cx = cx + ((vx[i] + vx[j]) * (cross >> 5));
            cy = cy + ((vy[i] + vy[j]) * (cross >> 5));
            perim = perim + oct_dist(vx[j] - vx[i], vy[j] - vy[i]);
            if (vx[i] < minx) { minx = vx[i]; }
            if (vx[i] > maxx) { maxx = vx[i]; }
            if (vy[i] < miny) { miny = vy[i]; }
            if (vy[i] > maxy) { maxy = vy[i]; }
        }

        int bbox = (maxx - minx) * (maxy - miny);
        acc = (acc * 31 + area2 + perim + bbox + (cx >> 6) + (cy >> 6)) & 2147483647;
    }

    return acc;
}
