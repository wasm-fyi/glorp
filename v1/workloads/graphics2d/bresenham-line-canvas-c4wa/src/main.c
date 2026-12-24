int b_abs(int x) {
    if (x < 0) { return -x; }
    return x;
}

void plot_add(int *fb, int x, int y, int val) {
    if (x >= 0 && x < 64 && y >= 0 && y < 64) {
        int idx = y * 64 + x;
        int nv = fb[idx] + val;
        if (nv > 255) { nv = 255; }
        fb[idx] = nv;
    }
}

extern int benchmark() {
    int *fb = (int *)1024;
    int i;
    for (i = 0; i < 4096; i = i + 1) {
        fb[i] = 0;
    }

    int seed = 246813;
    for (i = 0; i < 96; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x0 = (seed >> 16) & 63;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y0 = (seed >> 16) & 63;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x1 = (seed >> 16) & 63;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y1 = (seed >> 16) & 63;

        int dx = b_abs(x1 - x0);
        int dy = -b_abs(y1 - y0);
        int sx = -1;
        if (x0 < x1) { sx = 1; }
        int sy = -1;
        if (y0 < y1) { sy = 1; }
        int err = dx + dy;

        for (; 1; ) {
            plot_add(fb, x0, y0, 48);
            plot_add(fb, x0 + 1, y0, 12);
            plot_add(fb, x0, y0 + 1, 12);
            if (x0 == x1 && y0 == y1) { break; }
            int e2 = err * 2;
            if (e2 >= dy) {
                err = err + dy;
                x0 = x0 + sx;
            }
            if (e2 <= dx) {
                err = err + dx;
                y0 = y0 + sy;
            }
        }
    }

    int acc = 0;
    for (i = 0; i < 4096; i = i + 1) {
        if (fb[i] != 0) {
            acc = (acc * 31 + fb[i] + i) & 2147483647;
        }
    }
    return acc;
}
