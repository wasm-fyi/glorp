int bz_abs(int x) {
    if (x < 0) { return -x; }
    return x;
}

void flatten_cubic(int x0, int y0, int x1, int y1, int x2, int y2, int x3, int y3, int depth, int *out) {
    int dx = x3 - x0;
    int dy = y3 - y0;
    int d1 = bz_abs((x1 - x3) * dy - (y1 - y3) * dx);
    int d2 = bz_abs((x2 - x3) * dy - (y2 - y3) * dx);
    int tol = (bz_abs(dx) + bz_abs(dy)) * 24;

    if (depth >= 6 || (d1 + d2) <= tol) {
        out[0] = out[0] + 1;
        out[1] = (out[1] * 31 + bz_abs(dx) + bz_abs(dy) + x3 + y3) & 2147483647;
        return;
    }

    int x01 = (x0 + x1) >> 1;
    int y01 = (y0 + y1) >> 1;
    int x12 = (x1 + x2) >> 1;
    int y12 = (y1 + y2) >> 1;
    int x23 = (x2 + x3) >> 1;
    int y23 = (y2 + y3) >> 1;

    int x012 = (x01 + x12) >> 1;
    int y012 = (y01 + y12) >> 1;
    int x123 = (x12 + x23) >> 1;
    int y123 = (y12 + y23) >> 1;

    int xm = (x012 + x123) >> 1;
    int ym = (y012 + y123) >> 1;

    flatten_cubic(x0, y0, x01, y01, x012, y012, xm, ym, depth + 1, out);
    flatten_cubic(xm, ym, x123, y123, x23, y23, x3, y3, depth + 1, out);
}

extern int benchmark() {
    int *out = (int *)1024;
    out[0] = 0;
    out[1] = 0;
    int i;
    int seed = 112233;

    for (i = 0; i < 32; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x0 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y0 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x1 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y1 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x2 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y2 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int x3 = (seed >> 16) & 2047;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int y3 = (seed >> 16) & 2047;

        flatten_cubic(x0, y0, x1, y1, x2, y2, x3, y3, 0, out);
    }

    return out[1] ^ (out[0] * 1009);
}
