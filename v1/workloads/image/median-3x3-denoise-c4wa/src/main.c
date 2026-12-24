void cswap(int *a, int i, int j) {
    int x = a[i];
    int y = a[j];
    if (x > y) {
        a[i] = y;
        a[j] = x;
    }
}

int median9(int *w) {
    cswap(w, 1, 2); cswap(w, 4, 5); cswap(w, 7, 8);
    cswap(w, 0, 1); cswap(w, 3, 4); cswap(w, 6, 7);
    cswap(w, 1, 2); cswap(w, 4, 5); cswap(w, 7, 8);
    cswap(w, 0, 3); cswap(w, 5, 8); cswap(w, 4, 7);
    cswap(w, 3, 6); cswap(w, 1, 4); cswap(w, 2, 5);
    cswap(w, 4, 7); cswap(w, 4, 2); cswap(w, 6, 4);
    cswap(w, 4, 2);
    return w[4];
}

extern int benchmark() {
    char *img = (char *)1024;
    char *out = (char *)4096;
    int *win = (int *)8192;
    int w = 48;
    int h = 48;
    int seed = 987654321;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            seed = seed * 1664525 + 1013904223;
            int base = (x * 4 + y * 3) & 255;
            int r = (seed >> 16) & 63;
            if (r == 0) base = 0;
            else if (r == 1) base = 255;
            img[y * w + x] = (char)base;
            out[y * w + x] = (char)base;
        }
    }

    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            int k = 0;
            for (int dy = -1; dy <= 1; dy++) {
                int row = (y + dy) * w + x;
                for (int dx = -1; dx <= 1; dx++) {
                    win[k] = (int)img[row + dx] & 255;
                    k++;
                }
            }
            out[y * w + x] = (char)median9(win);
        }
    }

    int hash = 5381;
    for (int i = 0; i < w * h; i++) {
        hash = ((hash << 5) + hash) ^ ((int)out[i] & 255);
    }
    return hash;
}
