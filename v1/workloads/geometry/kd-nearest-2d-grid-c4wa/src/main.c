void kd_sort_range(int *px, int *py, int *id, int l, int r, int axis) {
    int i;
    int j;
    for (i = l + 1; i < r; i = i + 1) {
        int kx = px[i];
        int ky = py[i];
        int ki = id[i];
        int kval = kx;
        if (axis != 0) { kval = ky; }
        j = i - 1;
        for (; j >= l; ) {
            int jval = px[j];
            if (axis != 0) { jval = py[j]; }
            if (jval <= kval) { break; }
            px[j + 1] = px[j];
            py[j + 1] = py[j];
            id[j + 1] = id[j];
            j = j - 1;
        }
        px[j + 1] = kx;
        py[j + 1] = ky;
        id[j + 1] = ki;
    }
}

void kd_build(int *px, int *py, int *id, int l, int r, int depth) {
    if (r - l <= 1) { return; }
    int axis = depth & 1;
    kd_sort_range(px, py, id, l, r, axis);
    int mid = (l + r) >> 1;
    kd_build(px, py, id, l, mid, depth + 1);
    kd_build(px, py, id, mid + 1, r, depth + 1);
}

void kd_search(int *px, int *py, int *id, int l, int r, int depth, int qx, int qy, int *best) {
    if (l >= r) { return; }
    int mid = (l + r) >> 1;
    int dx = qx - px[mid];
    int dy = qy - py[mid];
    int d2 = dx * dx + dy * dy;
    if (d2 < best[0]) {
        best[0] = d2;
        best[1] = id[mid];
    }

    int diff = dx;
    if ((depth & 1) != 0) { diff = dy; }
    if (diff < 0) {
        kd_search(px, py, id, l, mid, depth + 1, qx, qy, best);
        if (diff * diff < best[0]) {
            kd_search(px, py, id, mid + 1, r, depth + 1, qx, qy, best);
        }
    } else {
        kd_search(px, py, id, mid + 1, r, depth + 1, qx, qy, best);
        if (diff * diff < best[0]) {
            kd_search(px, py, id, l, mid, depth + 1, qx, qy, best);
        }
    }
}

extern int benchmark() {
    int *px = (int *)1024;
    int *py = (int *)2048;
    int *id = (int *)3072;
    int *best = (int *)4096;
    int n = 128;
    int i;

    int seed = 445566;
    for (i = 0; i < n; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        px[i] = (seed >> 16) & 1023;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        py[i] = (seed >> 16) & 1023;
        id[i] = i;
    }

    kd_build(px, py, id, 0, n, 0);

    int acc = 0;
    for (i = 0; i < 256; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int qx = (seed >> 16) & 1023;
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int qy = (seed >> 16) & 1023;
        best[0] = 2147483647;
        best[1] = -1;
        kd_search(px, py, id, 0, n, 0, qx, qy, best);
        acc = (acc * 31 + best[0] + best[1] * 17) & 2147483647;
    }

    return acc;
}
