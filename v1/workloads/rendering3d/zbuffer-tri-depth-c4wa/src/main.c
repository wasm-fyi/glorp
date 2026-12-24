int edge_fn(int ax, int ay, int bx, int by, int cx, int cy) {
    return (cx - ax) * (by - ay) - (cy - ay) * (bx - ax);
}

extern int benchmark() {
    int *zbuf = (int *)1024;
    char *cbuf = (char *)12288;
    int W = 48;
    int H = 48;

    for (int i = 0; i < W * H; i++) {
        zbuf[i] = 65535;
        cbuf[i] = (char)0;
    }

    int seed = 61728394;
    int drawn = 0;

    for (int t = 0; t < 56; t++) {
        seed = seed * 1664525 + 1013904223;
        int x0 = (seed >> 18) % W;
        int y0 = (seed >> 12) % H;
        int z0 = 2000 + ((seed >> 6) & 16383);

        seed = seed * 1664525 + 1013904223;
        int x1 = (seed >> 18) % W;
        int y1 = (seed >> 12) % H;
        int z1 = 2000 + ((seed >> 6) & 16383);

        seed = seed * 1664525 + 1013904223;
        int x2 = (seed >> 18) % W;
        int y2 = (seed >> 12) % H;
        int z2 = 2000 + ((seed >> 6) & 16383);

        int area = edge_fn(x0, y0, x1, y1, x2, y2);
        if (area == 0) continue;
        if (area < 0) {
            int tx = x1; x1 = x2; x2 = tx;
            int ty = y1; y1 = y2; y2 = ty;
            int tz = z1; z1 = z2; z2 = tz;
            area = -area;
        }

        int minx = x0;
        if (x1 < minx) minx = x1;
        if (x2 < minx) minx = x2;
        int maxx = x0;
        if (x1 > maxx) maxx = x1;
        if (x2 > maxx) maxx = x2;
        int miny = y0;
        if (y1 < miny) miny = y1;
        if (y2 < miny) miny = y2;
        int maxy = y0;
        if (y1 > maxy) maxy = y1;
        if (y2 > maxy) maxy = y2;

        if (minx < 0) minx = 0;
        if (miny < 0) miny = 0;
        if (maxx >= W) maxx = W - 1;
        if (maxy >= H) maxy = H - 1;

        for (int y = miny; y <= maxy; y++) {
            for (int x = minx; x <= maxx; x++) {
                int w0 = edge_fn(x1, y1, x2, y2, x, y);
                int w1 = edge_fn(x2, y2, x0, y0, x, y);
                int w2 = edge_fn(x0, y0, x1, y1, x, y);
                if (w0 >= 0 && w1 >= 0 && w2 >= 0) {
                    int z = (w0 * z0 + w1 * z1 + w2 * z2) / area;
                    int idx = y * W + x;
                    if (z < zbuf[idx]) {
                        zbuf[idx] = z;
                        cbuf[idx] = (char)((t * 5 + 17) & 255);
                        drawn++;
                    }
                }
            }
        }
    }

    int digest = 216613626;
    for (int i = 0; i < W * H; i++) {
        digest = (digest ^ (zbuf[i] + ((int)cbuf[i] & 255))) * 16777619;
    }
    return digest ^ (drawn * 131);
}
