int orient(int ax, int ay, int bx, int by, int cx, int cy) {
    int v = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (v > 0) { return 1; }
    if (v < 0) { return -1; }
    return 0;
}

int imin(int a, int b) {
    if (a < b) { return a; }
    return b;
}

int imax(int a, int b) {
    if (a > b) { return a; }
    return b;
}

extern int benchmark() {
    int *x1 = (int *)1024;
    int *y1 = (int *)2048;
    int *x2 = (int *)3072;
    int *y2 = (int *)4096;
    int n = 80;
    int i;
    int j;

    int seed = 654321;
    for (i = 0; i < n; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        x1[i] = (seed >> 16) & 511;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        y1[i] = (seed >> 16) & 511;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        x2[i] = x1[i] + (((seed >> 16) & 255) - 128);
        seed = (seed * 1103515245 + 12345) & 2147483647;
        y2[i] = y1[i] + (((seed >> 16) & 255) - 128);
    }

    int hits = 0;
    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        int minx1 = imin(x1[i], x2[i]);
        int maxx1 = imax(x1[i], x2[i]);
        int miny1 = imin(y1[i], y2[i]);
        int maxy1 = imax(y1[i], y2[i]);
        for (j = i + 1; j < n; j = j + 1) {
            if (imax(x1[j], x2[j]) < minx1 || imin(x1[j], x2[j]) > maxx1) {
                continue;
            }
            if (imax(y1[j], y2[j]) < miny1 || imin(y1[j], y2[j]) > maxy1) {
                continue;
            }
            int o1 = orient(x1[i], y1[i], x2[i], y2[i], x1[j], y1[j]);
            int o2 = orient(x1[i], y1[i], x2[i], y2[i], x2[j], y2[j]);
            int o3 = orient(x1[j], y1[j], x2[j], y2[j], x1[i], y1[i]);
            int o4 = orient(x1[j], y1[j], x2[j], y2[j], x2[i], y2[i]);
            if (o1 != o2 && o3 != o4) {
                hits = hits + 1;
                acc = (acc * 31 + i * 97 + j) & 2147483647;
            }
        }
    }
    return acc ^ (hits * 1009);
}
